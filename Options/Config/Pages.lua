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
    title = L("Aussehen", "Appearance") })

-- The design the page shows: the choice in the preview, else the saved one. A family with an identity (not legacy or raid)
-- fixes corners and portrait shape itself; the minimal family the portrait style as well.
local function chosenDesign()
    return ns.VisualDesigns.Get(ns.VisualDesigns.Chosen())
end

local function setByDesign()
    local design = chosenDesign()
    return design ~= nil and design.params ~= nil and design.params.identity ~= nil
end

-- The portrait shape stays the player's choice in a family with arts of its own for the round portrait (modern).
local function portraitShapeByDesign()
    local design = chosenDesign()
    return setByDesign() and (design.params.identity.Pr == nil or ns.Identity.Style() ~= nil)
end

-- The frame styles that have art (Design/Identity.lua STYLES), after "as the design".
local STYLE_LABELS = {
    blade = L("Klinge", "Blade"), double = L("Doppelschnitt", "Double cut"), brackets = L("Klammern", "Brackets"),
    rail = L("Schiene", "Rail"), cells = L("Zellen", "Cells"),
}
local function frameStyles()
    local values = { { "design", L("Wie das Design", "As the design") } }
    for _, id in ipairs(ns.Identity.STYLES) do
        values[#values + 1] = { id, STYLE_LABELS[id] or id }
    end
    return values
end

local function portraitStyleByDesign()
    local design = chosenDesign()
    return setByDesign() and design.family == "minimal"
end

local portraitAsk = false -- the question after "Übernehmen"; memory only
local function designNote(desc, fixed)
    return function()
        if fixed() then
            return L("Vom Design festgelegt.", "Set by the design.")
        end
        return desc
    end
end

local function designValues()
    local out = {}
    local list = ns.VisualDesigns.List()
    for i = 1, #list do
        out[i] = { list[i].id, list[i].title }
    end
    return out
end

-- Preview strip: player, target and target of the target, the player cast bar and five group members in the design that is
-- chosen but not yet applied. The frames are plain (not secure) library frames of the owners "unitframes.preview" and
-- "groupframes" (GF.AdoptPreview) and a cast bar of the owner "castbars.preview" without a unit: they read the chosen design
-- themselves (ViewFor with preview = true), nothing is written. The chips switch the group between party, raid of 25 and
-- raid of 40; the state lives in the strip only.
local PREVIEW_UNITS = { "player", "target", "targettarget" }
local PREVIEW_GAP, PREVIEW_MARGIN, PREVIEW_ROW_GAP, MEMBER_GAP, MEMBER_COUNT = 24, 10, 20, 4, 5
local PREVIEW_ELEMENTS = { "health", "power", "classification", "name", "status", "portrait", "highlight" }
-- the group of the strip per state: kind of the frames, bracket of the raid, the units that stand for the members
local GROUP = {
    party = { kind = "party", keys = { "player", "party1", "party2", "party3", "party4" }, id = "zui_gf_stage_appearance" },
    raid25 = { kind = "raid", bracket = "medium", keys = { "raid1", "raid2", "raid3", "raid4", "raid5" },
        id = "zui_gf_stage_appearance_25_" },
    raid40 = { kind = "raid", bracket = "large", keys = { "raid1", "raid2", "raid3", "raid4", "raid5" },
        id = "zui_gf_stage_appearance_40_" },
}
local MEMBER_TARGET, MEMBER_THREAT, THREAT_LEVEL = 2, 3, 2

local function previewConfig(unit)
    local module = ns.UnitFrames
    return module and module.db and module.db[unit]
end

local function castConfig()
    local module = ns.Castbars
    return ns.Cast and module and module.db and module.db.player
end

local function hideMembers(stage, except)
    for state, list in pairs(stage.members) do
        if state ~= except then
            for i = 1, #list do
                if list[i]:IsShown() or list[i].zuiPreview then
                    ns.GroupFrames.EndPreviewFrame(list[i])
                end
            end
        end
    end
end

local function hideAll(stage)
    for k = 1, #stage.unitFrames do
        stage.unitFrames[k]:Hide()
    end
    if stage.bar then
        stage.bar:Hide()
    end
    if ns.GroupFrames then
        hideMembers(stage, nil)
    end
end

Schema.Preview("appearance", {
    height = 190,
    firstState = true,
    states = { { "party", L("Gruppe", "Party") }, { "raid25", L("Raid 25", "Raid 25") }, { "raid40", L("Raid 40", "Raid 40") } },
    build = function(stage)
        stage.unitFrames, stage.members, stage.memberFakes = {}, {}, {}
        stage.spell = { name = L("Feuerball", "Fireball"), icon = "Interface\\Icons\\Spell_Fire_FlameBolt", duration = 3,
            progress = 0.55, interruptible = true }
    end,
    update = function(stage, state)
        local group = GROUP[state] or GROUP.party
        local GF = ns.GroupFrames
        -- row 1: player, target, target of the target
        local unitsW, unitsH = PREVIEW_GAP * (#PREVIEW_UNITS - 1), 0
        for i = 1, #PREVIEW_UNITS do
            local cfg = ns.UF and previewConfig(PREVIEW_UNITS[i])
            if not cfg then -- the unit frame module is not loaded: an empty strip
                hideAll(stage)
                return
            end
            unitsW = unitsW + cfg.width
            unitsH = math.max(unitsH, cfg.height)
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
        -- row 2: the cast bar of the player (only with the castbars module)
        local castCfg = castConfig()
        local castW, castH = 0, 0
        if castCfg then
            castW, castH = castCfg.width or 200, castCfg.height
            if not stage.bar then
                stage.bar = ns.Cast.Create(stage.canvas, castCfg, { owner = "castbars.preview" })
                stage.bar.unit = "player" -- only the look of the player bar differs ("auto")
            end
        elseif stage.bar then
            stage.bar:Hide()
        end
        -- row 3: five members of the group (only with the group frames module)
        local gs = GF and GF.AdoptPreview and GF.settings(group.kind)
        local memberW, memberH, membersW = 0, 0, 0
        if gs then
            memberW, memberH = GF.FrameSize(group.kind, gs, group.bracket)
            membersW = MEMBER_COUNT * memberW + (MEMBER_COUNT - 1) * MEMBER_GAP
            local list = stage.members[state or "party"]
            if not list then
                list = {}
                stage.members[state or "party"] = list
            end
            for i = 1, MEMBER_COUNT do
                if not list[i] then
                    local frame = CreateFrame("Button", nil, stage.canvas)
                    frame:Hide()
                    GF.AdoptPreview(frame, group.kind, group.id .. i, group.bracket)
                    list[i] = frame
                end
            end
        end
        local width = math.max(unitsW, castW, membersW)
        local height = unitsH + (castH > 0 and PREVIEW_ROW_GAP + castH or 0) + (gs and PREVIEW_ROW_GAP + memberH or 0)
        local canvas = stage:Fit(width + 2 * PREVIEW_MARGIN, height + 2 * PREVIEW_MARGIN)

        local x = PREVIEW_MARGIN + (width - unitsW) / 2
        for i = 1, #PREVIEW_UNITS do
            local unit, frame = PREVIEW_UNITS[i], stage.unitFrames[i]
            local cfg = previewConfig(unit)
            frame.zuiW, frame.zuiH = cfg.width, cfg.height
            frame:SetSize(cfg.width, cfg.height)
            frame:ClearAllPoints()
            frame:SetPoint("TOPLEFT", canvas, "TOPLEFT", x, -(PREVIEW_MARGIN + (unitsH - cfg.height) / 2))
            x = x + cfg.width + PREVIEW_GAP
            local fake = {}
            for key, value in pairs(ns.Preview.Unit(unit)) do
                fake[key] = value
            end
            fake.threat = 0
            if unit == "target" then
                fake.classification = "elite" -- the elite ornament of the design shows (on the copy, not the source)
            end
            ns.UF.SetPreview(frame, fake)
            ns.UF.Restyle(frame, cfg)
        end
        local top = PREVIEW_MARGIN + unitsH + PREVIEW_ROW_GAP
        if castCfg then
            local bar = stage.bar
            bar:ClearAllPoints()
            bar:SetPoint("TOPLEFT", canvas, "TOPLEFT", PREVIEW_MARGIN + (width - castW) / 2, -top)
            ns.Cast.Style(bar, castCfg)
            ns.Cast.SetSize(bar, castW, castH)
            ns.Cast.SetPreview(bar, stage.spell)
            top = top + castH + PREVIEW_ROW_GAP
        end
        if gs then
            local list = stage.members[state or "party"]
            hideMembers(stage, state or "party")
            for i = 1, MEMBER_COUNT do
                local frame = list[i]
                frame:SetSize(memberW, memberH)
                GF.SetFrameSize(frame, memberW, memberH)
                frame:ClearAllPoints()
                frame:SetPoint("TOPLEFT", canvas, "TOPLEFT",
                    PREVIEW_MARGIN + (width - membersW) / 2 + (i - 1) * (memberW + MEMBER_GAP), -top)
                frame.zuiPrevTarget = i == MEMBER_TARGET
                GF.Restyle(frame)
                local fake = GF.PreviewMember(stage.memberFakes, group.keys[i], i, "damage")
                fake.threat = i == MEMBER_THREAT and THREAT_LEVEL or 0
                ns.UF.SetPreview(frame, fake)
            end
        elseif GF and GF.EndPreviewFrame then
            hideMembers(stage, nil)
        end
    end,
    release = function(stage)
        if stage.bar then
            stage.bar:Hide()
        end
        if ns.GroupFrames and stage.members then
            hideMembers(stage, nil)
        end
    end,
})

-- The design is chosen in two steps: the list only previews (nothing is written), "Übernehmen" writes the one key
-- `visualDesign`. "Bisherige Darstellung" removes the key. Neither path touches the style values or the presets.
Schema.Add("appearance", {
    { type = "select", path = "visualDesign",
        label = L("Design", "Design"),
        values = designValues,
        get = function()
            -- a saved or imported design the list does not offer (v1.raid, an unknown id) renders like the previous look
            return ns.VisualDesigns.Pending() or (ns.VisualDesigns.Effective())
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
    { type = "action", button = L("Übernehmen", "Apply"), key = "applyDesign", noSearch = true,
        label = L("Design übernehmen", "Apply design"),
        desc = function()
            return ns.VisualDesigns.CanCommit() and L("Noch nicht übernommen.", "Not applied yet.") or ""
        end,
        disabled = function()
            return not ns.VisualDesigns.CanCommit()
        end,
        run = function()
            local id = ns.VisualDesigns.pending
            if ns.VisualDesigns.Commit() then
                -- a design with a portrait in its identity shows its full shape only with a portrait: ask once per apply
                portraitAsk = ns.Presets ~= nil and ns.Presets.PortraitMissing(id)
                Config.OnSetting("visualDesign")
            end
        end },
    -- the question after "Übernehmen" (memory only; nothing is saved): "Einschalten" writes theme.portrait, "Ohne Porträt" nothing
    { type = "action", button = L("Einschalten", "Turn on"), key = "portraitAskOn", noSearch = true,
        label = L("Porträt", "Portrait"),
        desc = function()
            return L("Mit Porträt zeigt das Design seine volle Form. Porträt einschalten?",
                "The design shows its full shape with a portrait. Turn the portrait on?")
        end,
        hidden = function()
            return not portraitAsk
        end,
        run = function()
            portraitAsk = false
            ns.DB.Set("theme.portrait", "face")
            Config.OnSetting("visualDesign")
        end },
    { type = "action", button = L("Ohne Porträt", "Without portrait"), key = "portraitAskOff", noSearch = true,
        label = L("Weiter ohne Porträt", "Continue without portrait"),
        hidden = function()
            return not portraitAsk
        end,
        run = function()
            portraitAsk = false
            Config.OnSetting("visualDesign")
        end },

    { type = "header", label = L("Rahmenform", "Frame shape") },
    { type = "select", path = "theme.frameStyle",
        label = L("Stil der Einheitenframes", "Unit frame style"),
        desc = function()
            if not setByDesign() then
                return L("Nicht mit „Bisherige Darstellung“.", "Not with \"Previous look\".")
            end
            return L("Die Form des Stils in den Farben des Designs. Gilt für Spieler, Ziel und die kleinen Frames.",
                "The form of the style in the colours of the design. Applies to player, target and the small frames.")
        end,
        disabled = function()
            return not setByDesign()
        end,
        values = frameStyles },
    { type = "select", path = "theme.corner",
        label = L("Ecken", "Corners"),
        desc = designNote(L("In der Leistungsstufe „Schnell“ immer eckig.",
            "Always square at the performance level \"Fast\"."), setByDesign),
        disabled = setByDesign,
        values = {
            { 0, L("Eckig", "Square") }, { 3, L("Leicht gerundet", "Slightly rounded") },
            { 6, L("Gerundet", "Rounded") },
        } },
    { type = "slider", path = "theme.edgeWidth", min = 0, max = 4, step = 1, unit = "px",
        label = L("Akzentkante", "Accent edge"),
        desc = L("Breite in Pixel; bei 0 ist sie aus.", "Width in pixels; at 0 it is off.") },
    { type = "toggle", menu = true, path = "theme.classColorEdge",
        label = L("Akzentkante in Klassenfarbe", "Class-coloured accent edge"),
        desc = L("Gilt für Einheitenframes.",
            "Applies to unit frames.") },

    { type = "header", label = L("Porträt", "Portrait") },
    { type = "select", path = "theme.portrait",
        label = L("Porträtstil", "Portrait style"),
        desc = designNote(nil, portraitStyleByDesign),
        disabled = portraitStyleByDesign,
        values = {
            { "class", L("Klassensymbol", "Class icon") },
            { "face", L("2D-Porträt", "2D portrait") },
            { "model", L("3D-Modell", "3D model") },
            { "none", L("Kein Porträt", "No portrait") },
        } },
    { type = "select", path = "theme.portraitShape",
        label = L("Porträtform", "Portrait shape"),
        desc = designNote(L("Das 3D-Modell bleibt eckig.", "The 3D model stays square."), portraitShapeByDesign),
        disabled = portraitShapeByDesign,
        values = { { "square", L("Eckig", "Square") }, { "round", L("Rund", "Round") } } },
    { type = "select", menu = true, path = "theme.portraitRing",
        label = L("Porträtring", "Portrait ring"),
        desc = L("Nur bei runder Form.", "Only with the round shape."),
        disabled = function()
            return ns.Controls.Value("theme.portraitShape") ~= "round"
        end,
        values = {
            { "off", L("Aus", "Off") }, { "theme", L("Akzentfarbe", "Accent colour") },
            { "class", L("Klassenfarbe", "Class colour") },
        } },

    { type = "header", label = L("Schrift", "Font") },
    { type = "select", path = "theme.fontFace",
        label = L("Schrift", "Font"),
        desc = L("Gilt für alle Texte des Addons.", "Applies to all texts of the add-on."),
        values = function()
            return ns.D.FontFaceValues()
        end },
    { type = "slider", path = "theme.fontScale", min = 0.8, max = 1.4, step = 0.05, format = "%.2f",
        label = L("Schriftgröße", "Font scale") },
    { type = "select", path = "theme.hudOutline",
        label = L("Textkontur im HUD", "HUD text outline"),
        desc = L("Die Kontur macht Schrift auf unruhigem Hintergrund besser lesbar.",
            "The outline keeps text readable on a busy background."),
        values = {
            { "none", L("Keine", "None") }, { "thin", L("Dünn", "Thin") }, { "thick", L("Dick", "Thick") },
        } },

    { type = "header", label = L("Balken", "Bars") },
    { type = "select", path = "theme.barStyle",
        label = L("Balkenstil", "Bar style"),
        values = {
            { "plain", L("Einfarbig", "Plain") }, { "structured", L("Struktur", "Structured") },
            { "animated", L("Animiert", "Animated"), L("Bewegung nur an Einheitenframes.", "Motion on unit frames only.") },
            { "spatial", L("Verlauf", "Gradient") },
        } },
    { type = "select", menu = true, path = "theme.barTexture",
        label = L("Balkentextur", "Bar texture"),
        desc = L("Nur im Balkenstil Einfarbig.", "Only with the plain bar style."),
        disabled = function()
            return ns.Controls.Value("theme.barStyle") ~= "plain"
        end,
        values = {
            { "BarSoft", L("Weich", "Soft") }, { "BarGloss", L("Glänzend", "Glossy") },
            { "BarMatte", L("Matt", "Matte") }, { "Flat", L("Flach", "Flat") },
        } },
    { type = "slider", path = "theme.barBgDim", min = 0, max = 1, step = 0.05, percent = true,
        label = L("Balkenhintergrund abdunkeln", "Darken bar background"), },
    { type = "toggle", path = "theme.classColorBars",
        label = L("Balken in Klassenfarbe", "Class-coloured bars"), },
    { type = "slider", menu = true, path = "theme.classTint", min = 0, max = 0.6, step = 0.01, format = "%.2f",
        label = L("Klassenfarben abdunkeln", "Soften class colours"),
        desc = L("Wie weit Klassen- und Reaktionsfarben auf Balken zur Flächenfarbe hin gemischt werden, Text behält seine Farbe.",
            "How far class and reaction colours on bars are blended toward the panel colour, text keeps its colour.") },

    { type = "header", label = L("Flächen", "Surfaces") },
    { type = "toggle", path = "theme.shadow",
        label = L("Schatten", "Shadows"),
        desc = L("In der Leistungsstufe „Schnell“ immer aus.",
            "Always off at the performance level \"Fast\".") },
    { type = "slider", path = "theme.bgAlpha", min = 0, max = 1, step = 0.01, percent = true,
        label = L("Deckkraft der Hintergründe", "Background opacity"),
        desc = L("1 ist vollständig deckend.",
            "1 is fully opaque.") },
    { type = "slider", path = "theme.borderAlpha", min = 0, max = 1, step = 0.01, percent = true,
        label = L("Deckkraft der Rahmen", "Border opacity") },
    { type = "slider", path = "theme.gap", min = 0, max = 12, step = 1, unit = "px",
        label = L("Abstand zwischen Elementen", "Spacing between elements") },

    { type = "header", label = L("Akzent", "Accent") },
    { type = "color", path = "theme.accent", alpha = false,
        label = L("Akzentfarbe", "Accent colour"),
        desc = L("Für Akzentkante, Schalter und Hervorhebungen.",
            "For the accent edge, switches and highlights.") },
})
