local ADDON, ns = ...

local D, L, Presets, Setup = ns.D, ns.L, ns.Presets, ns.Setup
local Kit, Cards, Preview = ns.Config.Kit, ns.SetupCards, ns.SetupPreview

-- The steps of the setup wizard: style and density, role and play (with the folded "More options": the size), done.
-- The screen step (WizardScreen.lua) and the module step (WizardModules.lua) register themselves between them.
-- Every step is built on its first visit and returns { frame, Refresh }. A step reads and changes only Setup.choice
-- (through Setup.Choose); nothing here writes the database.

local function choice()
    return Setup.choice
end

-- The template key of the choice: the shared template the plan bases the layout on (Presets.ChoiceKey), the same for every
-- situation and role.
local function key(c)
    return Presets.ChoiceKey(c)
end

local function options(c, over)
    local o = { width = c.width, height = c.height, hudAspect = c.hudAspect, sizeStep = c.sizeStep, labels = false }
    for k, v in pairs(over or {}) do
        o[k] = v
    end
    return o
end

local function pick(field, value)
    return function()
        Setup.Choose(field, value)
    end
end

-- A row of text buttons at fixed places; `primary` marks the chosen one.
local function buttonRow(parent, count)
    local row = {}
    for i = 1, count do
        row[i] = Kit.Button(parent)
    end
    return row
end

-- 1. Design, arrangement and density --------------------------------------------------------------------------------------

-- The arrangement is the layout template (Presets.STYLES); the look is the visual design. Raid is a situation as well,
-- the "raid" arrangement is the template that puts the raid frames at the centre.
local STYLE_TEXT = {
    modern = L("Der Standard für alle Rollen.", "The default for every role."),
    minimal = L("Wenige, kleine Elemente und viel Platz für die Spielwelt.",
        "Few, small elements and plenty of room for the world."),
    tactical = L("Fürs PvP: große Gegner-Castbars und hoher Kontrast.",
        "For PvP: large enemy cast bars and high contrast."),
    raid = L("Kompakt und dicht: Die Raidframes stehen im Mittelpunkt.",
        "Compact and dense: the raid frames take centre stage."),
    classic = L("Nah am Original, mit Verbesserungen.", "Close to the original, with improvements."),
}
local ARRANGE_NAME = {}
for _, id in ipairs(Presets.STYLES) do
    ARRANGE_NAME[id] = Presets.StyleName(id)
end
Setup.ARRANGE_NAME = ARRANGE_NAME

-- The name of a design as the Appearance page shows it.
function Setup.DesignTitle(id)
    local def = ns.VisualDesigns.Get(id)
    return def and def.title or "-"
end

local DESIGN_W, DESIGN_GAP = 84, 7
local COLUMN_X = 492 -- the right column of the step: the preview
local TOP = 62 -- the strip with the two ways ("KennoBes Einstellungen" or set up yourself) above the rest of step 1

local function situationNames()
    return { solo = L("Solo", "Solo"), party = L("Gruppe", "Party"), raid = L("Raid", "Raid"), pvp = L("PvP", "PvP") }
end

local function styleStep(parent)
    Cards.Heading(parent, L("Design, Anordnung und Dichte", "Design, arrangement and density"),
        L("Das Design bestimmt das Aussehen, die Anordnung die Plätze, die Dichte wie viel zu sehen ist.",
            "The design sets the look, the arrangement the places, the density how much is shown."))
    local step = { frame = parent, cards = {}, arrangement = {}, designs = ns.VisualDesigns.List() }
    -- the two ways, first of all: the settings of the owner (written on top of the choice) or the steps below as before
    step.ways = {}
    for i, id in ipairs({ "owner", "self" }) do
        local way = Cards.New(parent, { id = id, w = 402, h = 52, onClick = function()
            Setup.SetOwner(id == "owner")
        end })
        way.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 410, -58)
        step.ways[id] = way
    end
    step.designTitle = Cards.Line(parent, 0, -58 - TOP, 400, "strong", "label", "text")
    step.designTitle:SetText(L("Design", "Design"))
    local n = #step.designs
    local pitch = n > 1 and math.min(DESIGN_W + DESIGN_GAP, math.floor((812 - DESIGN_W) / (n - 1))) or 0
    for i, def in ipairs(step.designs) do
        local card = Cards.New(parent, { id = def.id, w = DESIGN_W, h = 116, compact = true,
            preview = { w = 72, h = 64, design = true }, onClick = pick("visualDesign", def.id) })
        card.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * pitch, -80 - TOP)
        step.cards[def.id] = card
    end
    step.arrangeTitle = Cards.Line(parent, 0, -208 - TOP, 400, "strong", "label", "text")
    step.arrangeTitle:SetText(L("Anordnung", "Arrangement"))
    for i, id in ipairs(Presets.STYLES) do
        local button = Kit.Button(parent)
        button.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 98, -230 - TOP)
        step.arrangement[id] = button
    end
    step.arrangeDesc = Cards.Line(parent, 0, -266 - TOP, 480, "body", "small", "muted")
    step.densityTitle = Cards.Line(parent, 0, -306 - TOP, 300, "strong", "label", "text")
    step.densityTitle:SetText(L("Dichte", "Density"))
    step.density = buttonRow(parent, 3)
    for i, button in ipairs(step.density) do
        button.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 106, -328 - TOP)
    end
    step.densityDesc = Cards.Line(parent, 0, -364 - TOP, 480, "body", "small", "muted")
    step.densityCustom = Cards.Line(parent, 0, -410 - TOP, 480, "body", "small", "warning")
    step.previewTitle = Cards.Line(parent, COLUMN_X, -208 - TOP, 320, "strong", "label", "text")
    step.previewTitle:SetText(L("Vorschau", "Preview"))
    step.modes = buttonRow(parent, 4)
    for i, button in ipairs(step.modes) do
        button.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", COLUMN_X + (i - 1) * 80, -424 - TOP)
    end
    step.preview = Preview.New(parent, 320, 180)
    step.preview.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", COLUMN_X, -234 - TOP)
    function step:Refresh()
        local c = choice()
        local names = situationNames()
        self.ways.owner:SetText(L("KennoBes Einstellungen", "KennoBe's settings"),
            L("Aussehen, Frames, Plaketten und Module, wie KennoBe sie spielt.",
                "Look, frames, plates and modules, as KennoBe plays them."))
        self.ways.self:SetText(L("Selbst einrichten", "Set up yourself"),
            L("Design, Anordnung und Dichte selbst wählen.", "Choose design, arrangement and density yourself."))
        self.ways.owner:SetSelected(c.owner == true)
        self.ways.self:SetSelected(c.owner ~= true)
        -- the faction design is shown as the design it resolves to
        local shown = ns.VisualDesigns.Resolved(c.visualDesign)
        for _, def in ipairs(self.designs) do
            local card = self.cards[def.id]
            card:SetText(def.title)
            card:SetSelected(shown == def.id)
            card.preview:Set(def.id)
        end
        for _, id in ipairs(Presets.STYLES) do
            self.arrangement[id]:Configure({ label = ARRANGE_NAME[id], width = 94, primary = c.style == id,
                run = pick("style", id) })
        end
        self.arrangeDesc:SetText(STYLE_TEXT[c.style] or "")
        for i, def in ipairs(Presets.DENSITIES) do
            self.density[i]:Configure({ label = def.title, width = 100, primary = c.density == def.key,
                run = pick("density", def.key) })
            if c.density == def.key then
                self.densityDesc:SetText(def.desc)
            end
        end
        self.densityCustom:SetText(c.densityCustom and L("Deine eigene Auswahl wird ersetzt.",
            "Your own selection will be replaced.") or "")
        for i, id in ipairs(Presets.SITUATIONS) do
            self.modes[i]:Configure({ label = names[id], width = 76, primary = Setup.previewMode == id,
                run = function()
                    Setup.SetPreviewMode(id)
                end })
        end
        self.preview:Set(key(c), options(c, { labels = true, design = c.visualDesign }))
    end
    return step
end

-- 2. Role and play -----------------------------------------------------------------------------------------------------------

local ROLE_TEXT = {
    TANK = { L("Tank", "Tank"), "tank", L("Großes eigenes Leben, Bedrohung, Ziel des Ziels und defensive Abklingzeiten neben dir.",
        "Large own health, threat, target of target and defensive cooldowns next to you.") },
    HEALER = { L("Heiler", "Healer"), "healer", L("Gruppen- und Raidframes groß und nah an der Mitte, mit fehlendem Leben und Mana.",
        "Group and raid frames large and near the centre, with missing health and mana.") },
    DAMAGER = { L("Schaden", "Damage"), "damage", L("Klassenressource, Procs und Abklingzeiten mittig, eigene Debuffs am Ziel gut sichtbar.",
        "Class resource, procs and cooldowns central, your own debuffs on the target easy to see.") },
}
Setup.ROLE_TEXT = ROLE_TEXT

local MODE_TEXT = {
    solo = { L("Solo / Leveln", "Solo / levelling"), "units", L("Kompakte Frames, Platz für Quests und Welt.",
        "Compact frames, room for quests and the world.") },
    party = { L("Gruppe / Dungeon", "Group / dungeon"), "group", L("Gruppenframes mit Rollen, Debuffs und Casts.",
        "Group frames with roles, debuffs and casts.") },
    raid = { L("Raid", "Raid"), "layout", L("Platzsparende Raidframes, ein kompaktes HUD.", "Space-saving raid frames and a compact HUD.") },
    pvp = { L("PvP", "PvP"), "pvp", L("Große Ziel-, Fokus- und Gegner-Castbars.", "Large target, focus and enemy cast bars.") },
}

local SIZE_TEXT = { { L("Klein", "Small"), "85 %" }, { L("Normal", "Normal"), "100 %" }, { L("Groß", "Large"), "115 %" },
    { L("Sehr groß", "Very large"), "130 %" } }
local PERF = { "performance", "balanced", "visual" }
local PERF_TEXT = {
    performance = { L("Schnell", "Fast"), L("Keine Animationen und Schatten, für schwächere Rechner.",
        "No animations or shadows, for weaker machines.") },
    balanced = { L("Ausgewogen", "Balanced"), L("Weiche Balken und Übergänge an Spieler und Ziel. Der Standard.",
        "Smooth bars and transitions on player and target. The default.") },
    visual = { L("Mit Effekten", "Effects"), L("Zusätzlich Leuchteffekte und Animationen überall.",
        "Adds glow effects and animations everywhere.") },
}

function Setup.IsWide(width, height)
    return width / height > 16 / 9 + 0.02
end

local HUD_TEXT = {
    ["16:9"] = { L("16:9", "16:9"), L("Die Oberfläche bleibt kompakt in der Bildmitte.", "The interface stays compact in the middle.") },
    ["21:9"] = { L("21:9", "21:9"), L("Etwas breiter, die wichtigsten Elemente bleiben nah beieinander.",
        "A little wider, the key elements stay close together.") },
    full = { L("Volle Breite", "Full width"), L("Das HUD nutzt den ganzen Bildschirm, Elemente liegen weit auseinander.",
        "The HUD uses the whole screen, elements sit far apart.") },
}
local HUD_IDS = { "16:9", "21:9", "full" }

-- the texts of the choices that moved to the screen step (WizardScreen.lua) and the summary: one place
Setup.SIZE_TEXT, Setup.PERF, Setup.PERF_TEXT, Setup.HUD_TEXT, Setup.HUD_IDS = SIZE_TEXT, PERF, PERF_TEXT, HUD_TEXT, HUD_IDS

-- The sentence under the closed "More options": the size that applies then.
local function moreSentence(c)
    return string.format(L("Größe %s.", "Size %s."), SIZE_TEXT[c.sizeStep][1])
end

local function roleStep(parent)
    Cards.Heading(parent, L("Rolle und Spielweise", "Role and play"),
        L("Rolle und Situation bestimmen, welches Layout zuerst aktiv ist.",
            "Role and situation decide which layout is active first."))
    local step = { frame = parent, cards = {}, modes = {}, extra = 0 } -- the open part fits the window: no growth
    for i, id in ipairs(Presets.ROLES) do
        local card = Cards.New(parent, { id = id, w = 260, h = 140, icon = ROLE_TEXT[id][2], iconColor = id,
            onClick = pick("role", id) })
        card.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 276, -64)
        step.cards[id] = card
    end
    step.hint = Cards.Line(parent, 0, -210, 812, "body", "small", "muted")
    step.switch = Kit.Switch(parent)
    step.switch.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -242)
    step.switchTitle = Cards.Line(parent, 28, -242, 700, "strong", "label", "text")
    step.switchTitle:SetText(L("Automatisch umstellen", "Switch automatically"))
    step.switchDesc = Cards.Line(parent, 28, -264, 780, "body", "small", "muted")
    step.switchDesc:SetText(L("Layout und Anpassungen wechseln mit Rolle und Situation, nach dem Kampf.",
        "Layout and adjustments change with role and situation, after combat."))
    step.modeTitle = Cards.Line(parent, 0, -294, 700, "strong", "label", "text")
    step.modeTitle:SetText(L("Situation, für die jetzt eingerichtet wird", "Situation to set up now"))
    for i, id in ipairs(Presets.SITUATIONS) do
        local card = Cards.New(parent, { id = id, w = 191, h = 76, onClick = pick("mode", id) })
        card.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 207, -318)
        step.modes[id] = card
    end
    step.more = Kit.Button(parent)
    step.more.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -410)
    step.moreSentence = Cards.Line(parent, 150, -416, 660, "body", "small", "muted")
    -- the folded part: the size
    local open = {}
    step.open = open
    open.sizeTitle = Cards.Line(parent, 0, -450, 400, "strong", "label", "text")
    open.sizeTitle:SetText(L("Größe der Oberfläche", "Size of the interface"))
    open.sizes = buttonRow(parent, 4)
    for i, button in ipairs(open.sizes) do
        button.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 102, -472)
    end
    function step:Refresh()
        local c = choice()
        for _, id in ipairs(Presets.ROLES) do
            local card = self.cards[id]
            card:SetText(ROLE_TEXT[id][1], ROLE_TEXT[id][3], c.detectedRole == id and L("erkannt", "detected") or "")
            card:SetSelected(c.role == id)
        end
        self.hint:SetText(string.format(L("Erkannt: %s (%s). Du kannst die Rolle später in den Einstellungen festlegen.",
            "Detected: %s (%s). You can pin the role later in the settings."), ROLE_TEXT[c.detectedRole][1],
            Kit.RoleSource()))
        self.switch:Configure({ on = c.autoSwitch == true, onChange = function(value)
            Setup.Choose("autoSwitch", value)
        end })
        for _, id in ipairs(Presets.SITUATIONS) do
            self.modes[id]:SetText(MODE_TEXT[id][1], MODE_TEXT[id][3])
            self.modes[id]:SetSelected(c.mode == id)
        end
        local isOpen = Setup.moreOpen == true
        self.more:Configure({ label = isOpen and L("Weniger Optionen", "Fewer options") or L("Mehr Optionen", "More options"),
            run = function()
                Setup.SetMore(not Setup.moreOpen)
            end })
        self.moreSentence:SetShown(not isOpen)
        self.moreSentence:SetText(moreSentence(c))
        open.sizeTitle:SetShown(isOpen)
        for i = 1, 4 do
            open.sizes[i].frame:SetShown(isOpen)
            if isOpen then
                open.sizes[i]:Configure({ label = SIZE_TEXT[i][1], width = 98, primary = c.sizeStep == i,
                    enabled = Presets.CheckChoice(c, i), run = pick("sizeStep", i) })
            end
        end
    end
    return step
end

-- 3. Done --------------------------------------------------------------------------------------------------------------------------

-- The text of every group of Presets.Overwrites, read from the plan (Presets.Plan) that Apply writes.
local OVERWRITE_TEXT = {
    style = function(c, plan)
        if c.owner == true then
            -- the owner values replace font, colours and sizes as well: the plan names them, nothing is promised to stay
            return L("Design und KennoBes Einstellungen, auch Schrift und Größen",
                "Design and KennoBe's settings, also font and sizes")
        elseif c.visualDesign ~= nil and plan.keeps.font then
            return L("Design der Oberfläche (deine Farben, Schrift und Größen bleiben)",
                "Interface design (your colours, font and sizes stay)")
        elseif c.visualDesign ~= nil then
            return L("Design der Oberfläche", "Interface design")
        end
        return L("Stil und Farben der Oberfläche", "Style and colours of the interface")
    end,
    density = function()
        return L("Aktionsleisten, Cooldown-Gruppen, Klassenleiste, Hinweise", "Action bars, cooldown groups, class bar, alerts")
    end,
    role = function(c)
        if #Presets.LayoutRoles(c) > 1 then
            return L("Einstellungen der Rollen", "Settings of the roles")
        end
        return string.format(L("Einstellungen der Rolle %s", "Settings of the %s role"), ROLE_TEXT[c.role][1])
    end,
    class = function()
        return L("Klassenleiste deiner Klasse", "Class bar of your class")
    end,
    pvp = function()
        return L("PvP-Hervorhebungen an Castbars, Auren, Plaketten", "PvP emphasis on cast bars, auras, nameplates")
    end,
    layouts = function(c, plan)
        local lay = plan.layout
        if not lay then
            return L("Standardlayout", "Default layout")
        elseif lay.action == "keep" then
            return string.format(L("Standardlayout „%s“ bleibt auf dieser Anordnung", "Default layout “%s” stays on this arrangement"),
                lay.name)
        end
        return string.format(L("Standardlayout „%s“ bekommt diese Anordnung", "Default layout “%s” gets this arrangement"), lay.name)
    end,
    modules = function(c)
        return string.format(L("Modulschalter: %d geändert", "Module switches: %d changed"), #Presets.ModulesDiffering(c))
    end,
    smart = function(c)
        return string.format(L("Smart Layout: %s", "Smart Layout: %s"), Setup.SmartText(c.smart))
    end,
}

-- The state of Smart Layout in a word: off, right or free.
function Setup.SmartText(smart)
    if not smart or smart.enabled == false then
        return L("aus", "off")
    end
    return smart.side == "free" and L("frei", "free") or L("rechts", "right")
end

-- The lines of the block "This will be overwritten": { { keys = { group keys of Presets.Overwrites }, text } }, one line
-- per group, at most eight. Read from the plan, like Apply.
function Setup.OverwriteRows(c, plan)
    plan = plan or Presets.Plan(c)
    local rows = {}
    for _, k in ipairs(plan.overwrites) do
        rows[#rows + 1] = { keys = { k }, text = OVERWRITE_TEXT[k](c, plan) }
    end
    return rows
end

-- The lines of the block "This will be created": the new profile with its one layout, the copy of an adjusted default,
-- an own layout and the exceptions of the plan.
function Setup.CreateRows(c, plan)
    plan = plan or Presets.Plan(c)
    local rows = {}
    if plan.fresh then
        rows[#rows + 1] = string.format(L("Neues Profil „%s“", "New profile “%s”"), plan.profile)
        rows[#rows + 1] = L("Ein Layout für alle Situationen und Rollen", "One layout for every situation and role")
    end
    for _, l in ipairs(plan.layouts or {}) do
        if l.created and l.kind == "copy" then
            rows[#rows + 1] = Kit.Short(string.format(L("Kopie deines Standards: „%s“", "Copy of your default: “%s”"), l.name), 58)
        elseif l.created and l.kind == "own" then
            rows[#rows + 1] = Kit.Short(string.format(L("Eigenes Layout „%s“", "Own layout “%s”"), l.name), 58)
        elseif l.created and l.kind == "exception" then
            rows[#rows + 1] = Kit.Short(string.format(L("Layout „%s“ für %s", "Layout “%s” for %s"), l.name,
                ns.Names.Role(l.role)), 58)
        end
    end
    return rows
end

-- The sentence for a plan that Apply would refuse; "" for one it would take.
function Setup.PlanProblem(plan)
    if plan.ok then
        return ""
    elseif plan.error == "layoutlimit" then
        return L("Es sind höchstens 50 Layouts möglich. Lösche auf der Seite „Layouts“ nicht benötigte Layouts.",
            "At most 50 layouts are possible. Delete layouts you do not need on the Layouts page.")
    end
    return L("Diese Auswahl lässt sich nicht anwenden. Wähle eine andere Größe oder Anordnung.",
        "This choice cannot be applied. Pick another size or arrangement.")
end

-- The name of a value of a select setting as the settings show it (the value itself without one).
local function valueName(path, value)
    local control
    if ns.Schema and ns.Schema.Find then
        control = select(2, ns.Schema.Find(path))
    end
    local values = control and control.values
    if type(values) == "function" then
        values = values()
    end
    for _, v in ipairs(type(values) == "table" and values or {}) do
        if v[1] == value then
            return tostring(v[2])
        end
    end
    return tostring(value)
end

-- The lines on the left of the summary, all read from the plan that Apply writes (Presets.Plan of the same choice).
function Setup.SummaryRows(c, plan)
    plan = plan or Presets.Plan(c)
    local density = c.density
    for _, def in ipairs(Presets.DENSITIES) do
        if def.key == density then
            density = def.title
        end
    end
    local base = Setup.base or {}
    local rows = {
        string.format(L("Design: %s", "Design: %s"), c.visualDesign and Setup.DesignTitle(c.visualDesign) or "-"),
        string.format(L("Anordnung: %s", "Arrangement: %s"), ARRANGE_NAME[c.style] or "-"),
        string.format(L("Dichte: %s", "Density: %s"), density or "-"),
        string.format(L("Rolle: %s", "Role: %s"), ROLE_TEXT[c.role][1]),
        string.format(L("Situation: %s", "Situation: %s"), MODE_TEXT[c.mode] and MODE_TEXT[c.mode][1] or "-"),
    }
    -- the layout: one for every situation and role (or an own one the default does not use)
    local lay = plan.layout
    if lay and plan.mode == "layout" then
        rows[#rows + 1] = string.format(L("Layout: „%s“ (eigenes)", "Layout: “%s” (own)"), lay.name)
    elseif lay then
        rows[#rows + 1] = string.format(L("Layout: „%s“ für alles", "Layout: “%s” for everything"), lay.name)
    end
    if c.owner == true then
        table.insert(rows, 1, L("KennoBes Einstellungen: an", "KennoBe's settings: on"))
    end
    if c.smart then
        rows[#rows + 1] = string.format(L("Smart Layout: %s", "Smart Layout: %s"), Setup.SmartText(c.smart))
    end
    if plan.modules then
        rows[#rows + 1] = string.format(L("Module: %d an, %d aus", "Modules: %d on, %d off"), plan.modules.on, plan.modules.off)
    end
    rows[#rows + 1] = string.format(L("Größe: %s", "Size: %s"), SIZE_TEXT[c.sizeStep][1])
    for _, change in ipairs(plan.changes or {}) do
        if change.path == "theme.fontFace" and change.role == nil then
            rows[#rows + 1] = string.format(L("Schrift: %s", "Font: %s"), valueName(change.path, change.to))
        end
    end
    if plan.portrait then
        rows[#rows + 1] = L("Porträt: 2D-Porträt", "Portrait: 2D portrait")
    end
    -- what the player changed against the suggestion
    if c.perfProfile ~= base.perfProfile then
        rows[#rows + 1] = string.format(L("Leistungsstufe: %s", "Performance level: %s"), PERF_TEXT[c.perfProfile][1])
    end
    if c.hudAspect ~= base.hudAspect then
        rows[#rows + 1] = string.format(L("HUD-Breite: %s", "HUD width: %s"), HUD_TEXT[c.hudAspect][1])
    end
    if c.modules and base.modules then
        local titles = {}
        for _, m in ipairs(ns.Modules.List()) do
            local value, was = c.modules[m.id], base.modules[m.id]
            if value ~= nil and was ~= nil and value ~= was then
                titles[#titles + 1] = m.title
            end
        end
        if #titles > 0 then
            rows[#rows + 1] = Kit.Short(string.format(L("Geändert: %s", "Changed: %s"), table.concat(titles, ", ")), 52)
        end
    end
    return rows
end

-- The caption under the HUD preview: design, role, situation, modules (of the plan) and Smart Layout of the choice.
function Setup.PreviewCaption(c, plan)
    plan = plan or Presets.Plan(c)
    local on = plan.modules and plan.modules.on or 0
    return Kit.Short(string.format(L("%s · %s · %s · %d Module · Smart Layout %s", "%s · %s · %s · %d modules · Smart Layout %s"),
        c.visualDesign and Setup.DesignTitle(c.visualDesign) or "-", ROLE_TEXT[c.role][1], situationNames()[c.mode] or "-", on,
        Setup.SmartText(c.smart)), 70)
end

local LINES = 14 -- the settings of the owner, design, arrangement, density, role, situation, layout, Smart Layout, modules, size, font or portrait, performance level, HUD width, changed modules
local ROWS = 8
local CREATE_ROWS = 3
local ROW_H = 20
local CARDS_Y = -62 - LINES * 19 - 5

local function summaryStep(parent)
    Cards.Heading(parent, L("Fertig", "Done"),
        L("Mit „Fertig“ wird alles angelegt.", "“Done” creates everything."))
    local step = { frame = parent, lines = {}, cards = {}, rows = {}, createRows = {} }
    for i = 1, LINES do
        step.lines[i] = Cards.Line(parent, 0, -62 - (i - 1) * 19, 340, "body", "body", "text")
    end
    for i, id in ipairs({ "current", "newProfile" }) do
        local card = Cards.New(parent, { id = id, w = 340, h = 76, onClick = pick("target", id) })
        card.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, CARDS_Y - (i - 1) * 84)
        step.cards[id] = card
    end
    step.blockTitle = Cards.Line(parent, 372, -62, 440, "strong", "label", "text")
    step.blockTitle:SetText(L("Das wird überschrieben", "This will be overwritten"))
    for i = 1, ROWS do
        step.rows[i] = Cards.Line(parent, 372, -88 - (i - 1) * ROW_H, 440, "body", "body", "text")
    end
    step.blockEnd = Cards.Line(parent, 372, -88 - ROWS * ROW_H - 6, 440, "body", "small", "muted")
    step.blockEnd:SetText(L("Vorhandene Layouts und Profile bleiben erhalten.", "Existing layouts and profiles stay."))
    step.createTitle = Cards.Line(parent, 372, -62, 440, "strong", "label", "text")
    step.createTitle:SetText(L("Das wird angelegt", "This will be created"))
    for i = 1, CREATE_ROWS do
        step.createRows[i] = Cards.Line(parent, 372, -62, 440, "body", "body", "text")
    end
    step.problem = Cards.Line(parent, 0, CARDS_Y - 154, 340, "body", "small", "warning")
    step.preview = Preview.New(parent, 440, 130)
    step.preview.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 372, -366)
    step.caption = Cards.Line(parent, 372, -500, 440, "body", "small", "muted")
    function step:Refresh()
        local c = choice()
        local plan = Presets.Plan(c)
        self.plan = plan
        local rows = Setup.SummaryRows(c, plan)
        for i = 1, #self.lines do
            self.lines[i]:SetText(rows[i] or "")
        end
        local users = ns.DB.UsedBy(ns.DB.profileName)
        local shared = users > 1 and string.format(L(" Gilt für %d Charaktere.", " Applies to %d characters."), users) or ""
        self.cards.current:SetText(string.format(L("Aktuelles Profil „%s“", "Current profile “%s”"), ns.DB.profileName),
            L("Einstellungen und neue Layouts kommen in dieses Profil. Vorhandene Layouts bleiben unverändert.",
                "Settings and new layouts go into this profile. Existing layouts stay as they are.") .. shared,
            Setup.ProfileHasChanges() and "" or L("empfohlen", "recommended"))
        self.cards.newProfile:SetText(string.format(L("Neues Profil „%s“", "New profile “%s”"),
            Presets.NewProfileName(c.style, c.visualDesign)),
            L("Dein bisheriges Profil bleibt unberührt.", "Your current profile stays untouched."),
            Setup.ProfileHasChanges() and L("empfohlen", "recommended") or "")
        self.cards.current:SetSelected(c.target ~= "newProfile")
        self.cards.newProfile:SetSelected(c.target == "newProfile")
        self.problem:SetText(Setup.PlanProblem(plan))
        local block = Setup.OverwriteRows(c, plan)
        local fresh = c.target == "newProfile"
        self.overwrites = block
        self.blockTitle:SetShown(not fresh)
        self.blockEnd:SetShown(not fresh)
        for i = 1, #self.rows do
            self.rows[i]:SetText(block[i] and block[i].text or "")
            self.rows[i]:SetShown(not fresh and block[i] ~= nil)
        end
        -- the block of what is created follows the one above it
        local y = fresh and -62 or -88 - #block * ROW_H - 6
        if not fresh then
            self.blockEnd:ClearAllPoints()
            self.blockEnd:SetPoint("TOPLEFT", parent, "TOPLEFT", 372, y)
            y = y - 28
        end
        local create = Setup.CreateRows(c, plan)
        self.created = create
        self.createTitle:ClearAllPoints()
        self.createTitle:SetPoint("TOPLEFT", parent, "TOPLEFT", 372, y)
        self.createTitle:SetShown(#create > 0)
        for i = 1, #self.createRows do
            local line = self.createRows[i]
            line:ClearAllPoints()
            line:SetPoint("TOPLEFT", parent, "TOPLEFT", 372, y - 22 - (i - 1) * ROW_H)
            line:SetText(create[i] or "")
            line:SetShown(create[i] ~= nil)
        end
        self.preview:Set(plan.key or key(c), options(c, { labels = true, design = c.visualDesign, modules = plan.modules
            and plan.modules.values or c.modules, smart = c.smart }))
        self.caption:SetText(Setup.PreviewCaption(c, plan))
    end
    return step
end

Setup.RegisterStep({ id = "style", order = 10, build = styleStep,
    title = function() return L("Design und Anordnung", "Design and arrangement") end })
Setup.RegisterStep({ id = "role", order = 20, build = roleStep,
    title = function() return L("Rolle und Spielweise", "Role and play") end })
Setup.RegisterStep({ id = "summary", order = 90, build = summaryStep,
    title = function() return L("Fertig", "Done") end })
