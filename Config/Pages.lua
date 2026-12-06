local ADDON, ns = ...

local L, Schema, Themes, Config = ns.L, ns.Schema, ns.Themes, ns.Config

-- Schema pages for the settings that exist so far: general and appearance.

Schema.Page({ id = "general", order = 10, icon = "settings",
    title = L("Allgemein", "General"),
    desc = L("Größe, Bewegung und Barrierefreiheit der Oberfläche.",
        "Size, motion and accessibility of the interface.") })

-- The performance level is set on the page "Performance"; this row says which one is in use and goes there.
local perfLink = Schema.LinkRow(L("Leistungsstufe", "Performance level"), "performance")
perfLink.desc = function()
    return Config.PerfLevelName(ns.DB.Base("general.perfProfile"))
end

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
    perfLink,
    { type = "select", path = "general.animLevel",
        label = L("Animationsstufe", "Animation level"),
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
    desc = L("Stile, Formen, Flächen und Akzente aller ZENIAL-UI-Elemente.",
        "Styles, shapes, surfaces and accents of all ZENIAL UI elements.") })

local function designValues()
    local out = {}
    local list = ns.VisualDesigns.List()
    for i = 1, #list do
        out[i] = { list[i].id, list[i].title }
    end
    return out
end

-- Preview strip: player and target in the design that is chosen but not yet applied. The frames are plain (not secure)
-- library frames of the owner "unitframes.preview": they read the chosen design themselves (ViewFor with preview = true),
-- nothing is written.
local PREVIEW_UNITS = { "player", "target" }
local PREVIEW_GAP, PREVIEW_MARGIN = 24, 10
local PREVIEW_ELEMENTS = { "health", "power", "classification", "name", "status", "portrait", "highlight" }

local function previewConfig(unit)
    local module = ns.UnitFrames
    return module and module.db and module.db[unit]
end

Schema.Preview("appearance", {
    height = 96,
    build = function(stage)
        stage.unitFrames = {}
    end,
    update = function(stage)
        local total, tallest = PREVIEW_GAP * (#PREVIEW_UNITS - 1), 0
        for i = 1, #PREVIEW_UNITS do
            local cfg = ns.UF and previewConfig(PREVIEW_UNITS[i])
            if not cfg then -- the unit frame module is not loaded: an empty strip
                for k = 1, #stage.unitFrames do
                    stage.unitFrames[k]:Hide()
                end
                return
            end
            total = total + cfg.width
            tallest = math.max(tallest, cfg.height)
        end
        for i = 1, #PREVIEW_UNITS do
            if not stage.unitFrames[i] then
                local unit = PREVIEW_UNITS[i]
                local frame = CreateFrame("Button", nil, stage.canvas)
                frame:Hide()
                ns.UF.Adopt(frame, unit, nil, previewConfig(unit), PREVIEW_ELEMENTS, "unitframes.preview")
                stage.unitFrames[i] = frame
            end
        end
        local canvas = stage:Fit(total + 2 * PREVIEW_MARGIN, tallest + 2 * PREVIEW_MARGIN)
        local x = PREVIEW_MARGIN
        for i = 1, #PREVIEW_UNITS do
            local unit, frame = PREVIEW_UNITS[i], stage.unitFrames[i]
            local cfg = previewConfig(unit)
            frame.zuiW, frame.zuiH = cfg.width, cfg.height
            frame:SetSize(cfg.width, cfg.height)
            frame:ClearAllPoints()
            frame:SetPoint("LEFT", canvas, "LEFT", x, 0)
            x = x + cfg.width + PREVIEW_GAP
            local fake = {}
            for key, value in pairs(ns.Preview.Unit(unit)) do
                fake[key] = value
            end
            fake.threat = 0
            ns.UF.SetPreview(frame, fake)
            ns.UF.Restyle(frame, cfg)
        end
    end,
})

-- The design is chosen in two steps: the list only previews (nothing is written), "Übernehmen" writes the one key
-- `visualDesign`. "Bisherige Darstellung" removes the key. Neither path touches the style values or the presets.
Schema.Add("appearance", {
    { type = "header", label = L("Design", "Design") },
    { type = "select", path = "visualDesign",
        label = L("Design", "Design"),
        values = designValues,
        get = function()
            -- a saved or imported design the list does not offer (v1.raid, an unknown id) renders like the previous look
            local id = ns.VisualDesigns.Chosen()
            local design = ns.VisualDesigns.Get(id)
            return (design and not design.unlisted) and id or "legacy"
        end,
        set = function(id)
            ns.VisualDesigns.Preview(id)
            Config.OnSetting("visualDesign") -- the button "Übernehmen" follows; nothing has been written
        end,
        reset = function()
            ns.VisualDesigns.Reset()
        end,
        isDefault = function()
            return ns.VisualDesigns.Pending() == nil and ns.DB.IsDefault("visualDesign")
        end },
    { type = "action", button = L("Übernehmen", "Apply"),
        label = L("Vorschau übernehmen", "Apply preview"),
        disabled = function()
            return not ns.VisualDesigns.CanCommit()
        end,
        run = function()
            ns.VisualDesigns.Commit()
        end },

    { type = "header", label = L("Balken", "Bars") },
    { type = "select", path = "theme.barStyle",
        label = L("Balkenstil", "Bar style"),
        values = {
            { "plain", L("Einfarbig", "Plain") }, { "structured", L("Struktur", "Structured") },
            { "animated", L("Animiert", "Animated"), L("Bewegung nur an Einheitenframes.", "Motion on unit frames only.") },
            { "spatial", L("Verlauf", "Gradient") },
        } },
    { type = "select", more = true, path = "theme.barTexture",
        label = L("Balkentextur", "Bar texture"),
        desc = L("Nur im Balkenstil Einfarbig.", "Only with the plain bar style."),
        disabled = function()
            return ns.Controls.Value("theme.barStyle") ~= "plain"
        end,
        values = {
            { "BarSoft", L("Weich", "Soft") }, { "BarGloss", L("Glänzend", "Glossy") },
            { "BarMatte", L("Matt", "Matte") }, { "Flat", L("Flach", "Flat") },
        } },
    { type = "slider", more = true, path = "theme.barBgDim", min = 0, max = 1, step = 0.05, format = "%.2f",
        label = L("Balkenhintergrund abdunkeln", "Darken bar background"), },
    { type = "toggle", path = "theme.classColorBars",
        label = L("Balken in Klassenfarbe", "Class-coloured bars"), },
    { type = "slider", more = true, path = "theme.classTint", min = 0, max = 0.6, step = 0.01, format = "%.2f",
        label = L("Klassenfarben abdunkeln", "Soften class colours"),
        desc = L("Wie weit Klassen- und Reaktionsfarben auf Balken zur Flächenfarbe hin gemischt werden, Text behält seine Farbe.",
            "How far class and reaction colours on bars are blended toward the panel colour, text keeps its colour.") },

    { type = "header", label = L("Flächen", "Surfaces") },
    { type = "select", more = true, path = "theme.corner",
        label = L("Ecken", "Corners"),
        desc = L("In der Leistungsstufe „Performance“ immer eckig.",
            "Always square at the performance level \"Performance\"."),
        values = {
            { 0, L("Eckig", "Square") }, { 3, L("Leicht gerundet", "Slightly rounded") },
            { 6, L("Gerundet", "Rounded") },
        } },
    { type = "toggle", more = true, path = "theme.shadow",
        label = L("Schatten", "Shadows"),
        desc = L("In der Leistungsstufe „Performance“ immer aus.",
            "Always off at the performance level \"Performance\".") },
    { type = "slider", path = "theme.bgAlpha", min = 0, max = 1, step = 0.01, format = "%.2f",
        label = L("Deckkraft der Hintergründe", "Background opacity"),
        desc = L("1 ist vollständig deckend.",
            "1 is fully opaque.") },
    { type = "slider", more = true, path = "theme.borderAlpha", min = 0, max = 1, step = 0.01, format = "%.2f",
        label = L("Deckkraft der Rahmen", "Border opacity") },
    { type = "slider", more = true, path = "theme.gap", min = 0, max = 12, step = 1, unit = "px",
        label = L("Abstand zwischen Elementen", "Spacing between elements") },

    { type = "header", label = L("Akzent", "Accent") },
    { type = "color", path = "theme.accent", alpha = false,
        label = L("Akzentfarbe", "Accent colour"),
        desc = L("Für Akzentkante, Schalter und Hervorhebungen.",
            "For the accent edge, switches and highlights.") },
    { type = "toggle", path = "theme.edge",
        label = L("Akzentkante", "Accent edge") },
    { type = "slider", more = true, path = "theme.edgeWidth", min = 1, max = 4, step = 1, unit = "px",
        label = L("Breite der Akzentkante", "Accent edge width"),
        disabled = function()
            return ns.Controls.Value("theme.edge") ~= true
        end },
    { type = "toggle", more = true, path = "theme.classColorEdge",
        label = L("Akzentkante in Klassenfarbe", "Class-coloured accent edge"),
        desc = L("Gilt für Einheitenframes.",
            "Applies to unit frames.") },

    { type = "header", label = L("Text und Porträt", "Text and portrait") },
    { type = "select", path = "theme.fontFace",
        label = L("Schrift", "Font"),
        desc = L("Gilt für alle Texte des Addons.", "Applies to all texts of the add-on."),
        values = function()
            return ns.D.FontFaceValues()
        end },
    { type = "slider", path = "theme.fontScale", min = 0.8, max = 1.4, step = 0.05, format = "%.2f",
        label = L("Schriftgröße", "Font scale") },
    { type = "select", more = true, path = "theme.hudOutline",
        label = L("Textkontur im HUD", "HUD text outline"),
        desc = L("Die Kontur macht Schrift auf unruhigem Hintergrund besser lesbar.",
            "The outline keeps text readable on a busy background."),
        values = {
            { "none", L("Keine", "None") }, { "thin", L("Dünn", "Thin") }, { "thick", L("Dick", "Thick") },
        } },
    { type = "select", path = "theme.portrait",
        label = L("Porträtstil", "Portrait style"),
        values = {
            { "class", L("Klassensymbol", "Class icon") },
            { "face", L("2D-Porträt", "2D portrait") },
            { "model", L("3D-Modell", "3D model") },
            { "none", L("Kein Porträt", "No portrait") },
        } },
    { type = "select", more = true, path = "theme.portraitShape",
        label = L("Porträtform", "Portrait shape"),
        desc = L("Das 3D-Modell bleibt eckig.", "The 3D model stays square."),
        values = { { "square", L("Eckig", "Square") }, { "round", L("Rund", "Round") } } },
    { type = "select", more = true, path = "theme.portraitRing",
        label = L("Porträtring", "Portrait ring"),
        desc = L("Nur bei runder Form.", "Only with the round shape."),
        disabled = function()
            return ns.Controls.Value("theme.portraitShape") ~= "round"
        end,
        values = {
            { "off", L("Aus", "Off") }, { "theme", L("Akzentfarbe", "Accent colour") },
            { "class", L("Klassenfarbe", "Class colour") },
        } },
})
