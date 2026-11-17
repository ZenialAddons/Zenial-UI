local ADDON, ns = ...

local D, L, Presets, Setup = ns.D, ns.L, ns.Presets, ns.Setup
local Kit, Cards, Preview = ns.Config.Kit, ns.SetupCards, ns.SetupPreview

-- The three steps of the setup wizard: 1 style and density, 2 role and play (with the folded "More options"), 3 done.
-- Every step is built on its first visit and returns { frame, Refresh }. A step reads and changes only Setup.choice
-- (through Setup.Choose); nothing here writes the database.

local function choice()
    return Setup.choice
end

-- The preset key of version 2 of the choice (style, situation, role, density); without a density the one of version 1.
local function key(c, style, mode, role, density)
    return Presets.Key(style or c.style, mode or c.mode, role or c.role, density or c.density)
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

-- 1. Style and density ------------------------------------------------------------------------------------------------------

local STYLE_TEXT = {
    modern = L("Ausgewogen. Der Standard für alle Rollen.",
        "Balanced. The default for every role."),
    minimal = L("Reduziert: wenige, kleine Elemente und viel Platz für die Spielwelt.",
        "Reduced: few, small elements and plenty of room for the world."),
    tactical = L("Fürs PvP: große Gegner-Castbars und hoher Kontrast.",
        "For PvP: large enemy cast bars and high contrast."),
    raid = L("Kompakt und dicht: Die Raidframes stehen im Mittelpunkt.",
        "Compact and dense: the raid frames take centre stage."),
    classic = L("Nah am Original, mit Verbesserungen.", "Close to the original, with improvements."),
}

-- The situation in which the five arrangements differ most (the same one for every card).
local STYLE_SITUATION = "party"

local function situationNames()
    return { solo = L("Solo", "Solo"), party = L("Gruppe", "Party"), raid = L("Raid", "Raid"), pvp = L("PvP", "PvP") }
end

local function styleStep(parent)
    Cards.Heading(parent, L("Stil und Dichte", "Style and density"),
        L("Der Stil bestimmt das Aussehen, die Dichte, wie viel zu sehen ist.",
            "The style sets the look, the density how much is shown."))
    local step = { frame = parent, cards = {} }
    for i, id in ipairs(Presets.STYLES) do
        local card = Cards.New(parent, { id = id, w = 152, h = 254, preview = { w = 140, h = 150, style = true },
            onClick = pick("style", id) })
        card.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 165, -64)
        step.cards[id] = card
    end
    step.densityTitle = Cards.Line(parent, 0, -330, 300, "strong", "label", "text")
    step.densityTitle:SetText(L("Dichte", "Density"))
    step.density = buttonRow(parent, 3)
    for i, button in ipairs(step.density) do
        button.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 106, -352)
    end
    step.densityDesc = Cards.Line(parent, 0, -388, 424, "body", "small", "muted")
    step.densityCustom = Cards.Line(parent, 0, -434, 424, "body", "small", "warning")
    step.previewTitle = Cards.Line(parent, 0, -458, 424, "strong", "label", "text")
    step.previewTitle:SetText(L("Vorschau", "Preview"))
    step.modes = buttonRow(parent, 4)
    for i, button in ipairs(step.modes) do
        button.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 106, -478)
    end
    step.preview = Preview.New(parent, 320, 180)
    step.preview.frame:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -334)
    function step:Refresh()
        local c = choice()
        local names = situationNames()
        for _, id in ipairs(Presets.STYLES) do
            local card = self.cards[id]
            card:SetText(ns.Themes.presets[id].title, STYLE_TEXT[id])
            card:SetSelected(c.style == id)
            card.preview:Set(id, key(c, id, STYLE_SITUATION, c.role or "DAMAGER"), options(c))
        end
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
            self.modes[i]:Configure({ label = names[id], width = 100, primary = Setup.previewMode == id,
                run = function()
                    Setup.SetPreviewMode(id)
                end })
        end
        self.preview:Set(key(c, nil, Setup.previewMode), options(c, { labels = true }))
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
    performance = { L("Performance", "Performance"), L("Keine Animationen und Schatten, für schwächere Rechner.",
        "No animations or shadows, for weaker machines.") },
    balanced = { L("Balanced", "Balanced"), L("Weiche Balken und Übergänge an Spieler und Ziel. Der Standard.",
        "Smooth bars and transitions on player and target. The default.") },
    visual = { L("Visual", "Visual"), L("Zusätzlich Leuchteffekte und Animationen überall.",
        "Adds glow effects and animations everywhere.") },
}

local KNOWN_ASPECTS = { { "4:3", 4 / 3 }, { "16:10", 1.6 }, { "16:9", 16 / 9 }, { "21:9", 2.37 }, { "32:9", 32 / 9 } }

function Setup.AspectName(width, height)
    local ratio, best, bestDiff = width / height, nil, 1e9
    for _, known in ipairs(KNOWN_ASPECTS) do
        local diff = math.abs(known[2] - ratio)
        if diff < bestDiff then
            best, bestDiff = known[1], diff
        end
    end
    if bestDiff > 0.08 then
        return string.format("%.2f:1", ratio)
    end
    return best
end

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

-- The sentence under the closed "More options": the values that apply then.
local function moreSentence(c)
    local text = string.format(L("Größe %s, Leistungsstufe %s.", "Size %s, performance level %s."),
        SIZE_TEXT[c.sizeStep][1], PERF_TEXT[c.perfProfile][1])
    if Setup.IsWide(c.width, c.height) then
        text = string.format(L("Größe %s, HUD-Breite %s, Leistungsstufe %s.", "Size %s, HUD width %s, performance level %s."),
            SIZE_TEXT[c.sizeStep][1], HUD_TEXT[c.hudAspect][1], PERF_TEXT[c.perfProfile][1])
    end
    return text
end

local EXTRA = 100 -- the window grows by this much while "More options" is open

local function roleStep(parent)
    Cards.Heading(parent, L("Rolle und Spielweise", "Role and play"),
        L("Rolle und Situation bestimmen, welches Layout zuerst aktiv ist.",
            "Role and situation decide which layout is active first."))
    local step = { frame = parent, cards = {}, modes = {}, extra = 0 }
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
    -- the folded part: size, performance level, HUD width, the step-by-step start
    local open = {}
    step.open = open
    open.sizeTitle = Cards.Line(parent, 0, -450, 400, "strong", "label", "text")
    open.sizeTitle:SetText(L("Größe der Oberfläche", "Size of the interface"))
    open.sizes = buttonRow(parent, 4)
    for i, button in ipairs(open.sizes) do
        button.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 102, -472)
    end
    open.perfTitle = Cards.Line(parent, 430, -450, 380, "strong", "label", "text")
    open.perfTitle:SetText(L("Leistungsstufe", "Performance level"))
    open.perf = buttonRow(parent, 3)
    for i, button in ipairs(open.perf) do
        button.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 430 + (i - 1) * 104, -472)
    end
    open.perfDesc = Cards.Line(parent, 430, -508, 380, "body", "small", "muted")
    open.hudTitle = Cards.Line(parent, 0, -508, 400, "strong", "label", "text")
    open.hudTitle:SetText(L("HUD-Breite", "HUD width"))
    open.huds = buttonRow(parent, 3)
    for i, button in ipairs(open.huds) do
        button.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 126, -530)
    end
    open.cautious = Kit.Switch(parent)
    open.cautious.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -566)
    open.cautiousTitle = Cards.Line(parent, 28, -566, 700, "strong", "label", "text")
    open.cautiousTitle:SetText(L("Schrittweise umstellen", "Switch over step by step"))
    open.cautiousDesc = Cards.Line(parent, 28, -588, 780, "body", "small", "muted")
    open.cautiousDesc:SetText(L("Aktionsleisten, Gruppenframes, Namensplaketten sowie Buffs und Debuffs bleiben bei der Blizzard-Oberfläche, bis du sie auf der Startseite einschaltest.",
        "Action bars, group frames, nameplates and buffs and debuffs stay with the Blizzard interface until you switch them on on the start page."))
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
        self.extra = isOpen and EXTRA or 0
        self.more:Configure({ label = isOpen and L("Weniger Optionen", "Fewer options") or L("Mehr Optionen", "More options"),
            run = function()
                Setup.SetMore(not Setup.moreOpen)
            end })
        self.moreSentence:SetShown(not isOpen)
        self.moreSentence:SetText(moreSentence(c))
        local wide = Setup.IsWide(c.width, c.height)
        for _, w in ipairs({ open.sizeTitle, open.perfTitle, open.perfDesc, open.cautious.frame, open.cautiousTitle,
            open.cautiousDesc }) do
            w:SetShown(isOpen)
        end
        open.hudTitle:SetShown(isOpen and wide)
        for i = 1, 4 do
            open.sizes[i].frame:SetShown(isOpen)
            if isOpen then
                open.sizes[i]:Configure({ label = SIZE_TEXT[i][1], width = 98, primary = c.sizeStep == i,
                    enabled = Presets.CheckChoice(c, i), run = pick("sizeStep", i) })
            end
        end
        for i, id in ipairs(PERF) do
            open.perf[i].frame:SetShown(isOpen)
            if isOpen then
                open.perf[i]:Configure({ label = PERF_TEXT[id][1], width = 100, primary = c.perfProfile == id,
                    run = pick("perfProfile", id) })
            end
        end
        open.perfDesc:SetText(PERF_TEXT[c.perfProfile][2])
        for i, id in ipairs(HUD_IDS) do
            open.huds[i].frame:SetShown(isOpen and wide)
            if isOpen and wide then
                open.huds[i]:Configure({ label = HUD_TEXT[id][1], width = 120, primary = c.hudAspect == id,
                    run = pick("hudAspect", id) })
            end
        end
        if isOpen then
            open.cautious:Configure({ on = c.cautious == true, onChange = function(value)
                Setup.Choose("cautious", value)
            end })
        end
    end
    return step
end

-- 3. Done --------------------------------------------------------------------------------------------------------------------------

local OVERWRITE_TEXT = {
    style = function()
        return L("Stil und Farben der Oberfläche", "Style and colours of the interface")
    end,
    density = function()
        return L("Aktionsleisten, Cooldown-Gruppen, Klassenleiste, Hinweise", "Action bars, cooldown groups, class bar, alerts")
    end,
    role = function(c)
        if #Presets.LayoutRoles(c) > 1 then
            return L("Einstellungen der Rollen, als Anpassung je Rolle", "Role settings, as an adjustment per role")
        end
        return string.format(L("Einstellungen der Rolle %s", "Settings of the %s role"), ROLE_TEXT[c.role][1])
    end,
    class = function()
        return L("Schalter der Klassenleiste deiner Klasse", "Class bar switches of your class")
    end,
    pvp = function()
        return L("PvP-Hervorhebungen an Castbars, Auren, Plaketten", "PvP emphasis on cast bars, auras, nameplates")
    end,
    layouts = function()
        return L("Zuordnung der Layouts je Situation und Rolle", "Assignment of layouts per situation and role")
    end,
}

-- The lines of the block "This will be overwritten": { { keys = { group keys of Presets.Overwrites }, text } }, at most
-- five. Class bar and PvP emphasis share a line when all six groups apply.
function Setup.OverwriteRows(c)
    local keys = Presets.Overwrites(c)
    local rows = {}
    for _, k in ipairs(keys) do
        rows[#rows + 1] = { keys = { k }, text = OVERWRITE_TEXT[k](c) }
    end
    if #rows > 5 then
        local pvp
        for i, row in ipairs(rows) do
            if row.keys[1] == "pvp" then
                pvp = i
            end
        end
        for i, row in ipairs(rows) do
            if row.keys[1] == "class" and pvp == i + 1 then
                row.keys[2] = "pvp"
                row.text = L("Klassenleiste und PvP-Hervorhebungen", "Class bar and PvP emphasis")
                table.remove(rows, pvp)
                break
            end
        end
    end
    return rows
end

local function summaryStep(parent)
    Cards.Heading(parent, L("Fertig", "Done"),
        L("Mit „Fertig“ wird alles angelegt. Bis dahin bleibt deine Oberfläche unverändert.",
            "“Done” creates everything. Until then your interface stays as it is."))
    local step = { frame = parent, lines = {}, cards = {}, rows = {} }
    for i = 1, 9 do
        step.lines[i] = Cards.Line(parent, 0, -62 - (i - 1) * 19, 340, "body", "body", "text")
    end
    for i, id in ipairs({ "current", "newProfile" }) do
        local card = Cards.New(parent, { id = id, w = 340, h = 76, onClick = pick("target", id) })
        card.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -246 - (i - 1) * 84)
        step.cards[id] = card
    end
    step.blockTitle = Cards.Line(parent, 372, -62, 440, "strong", "label", "text")
    step.blockTitle:SetText(L("Das wird überschrieben", "This will be overwritten"))
    for i = 1, 5 do
        step.rows[i] = Cards.Line(parent, 372, -88 - (i - 1) * 22, 440, "body", "body", "text")
    end
    step.blockEnd = Cards.Line(parent, 372, -206, 440, "body", "small", "muted")
    step.blockEnd:SetText(L("Vorhandene Layouts und Profile bleiben erhalten.", "Existing layouts and profiles stay."))
    step.unchanged = Cards.Line(parent, 372, -62, 440, "body", "body", "text")
    step.unchanged:SetText(L("Dein aktuelles Profil bleibt unverändert.", "Your current profile stays unchanged."))
    function step:Refresh()
        local c = choice()
        local titles = {}
        for _, id in ipairs(Presets.CautiousModules()) do
            titles[#titles + 1] = ns.Modules.Get(id).title
        end
        local density = c.density
        for _, def in ipairs(Presets.DENSITIES) do
            if def.key == density then
                density = def.title
            end
        end
        local base = Setup.base or {}
        local rows = {
            string.format(L("Stil: %s", "Style: %s"), ns.Themes.presets[c.style].title),
            string.format(L("Dichte: %s", "Density: %s"), density or "-"),
            string.format(L("Rolle: %s", "Role: %s"), ROLE_TEXT[c.role][1]),
            string.format(L("Situation: %s", "Situation: %s"), MODE_TEXT[c.mode][1]),
            c.autoSwitch and L("Automatisch umstellen: an", "Switch automatically: on")
                or L("Automatisch umstellen: aus", "Switch automatically: off"),
        }
        -- what "More options" changed
        if c.sizeStep ~= base.sizeStep then
            rows[#rows + 1] = string.format(L("Größe: %s", "Size: %s"), SIZE_TEXT[c.sizeStep][1])
        end
        if c.perfProfile ~= base.perfProfile then
            rows[#rows + 1] = string.format(L("Leistungsstufe: %s", "Performance level: %s"), PERF_TEXT[c.perfProfile][1])
        end
        if c.hudAspect ~= base.hudAspect then
            rows[#rows + 1] = string.format(L("HUD-Breite: %s", "HUD width: %s"), HUD_TEXT[c.hudAspect][1])
        end
        if c.cautious ~= base.cautious then
            rows[#rows + 1] = c.cautious and string.format(L("Bleibt bei Blizzard: %s", "Stays with Blizzard: %s"), table.concat(titles, ", "))
                or L("Schrittweise umstellen: aus", "Switch over step by step: off")
        end
        for i = 1, #self.lines do
            self.lines[i]:SetText(rows[i] or "")
        end
        self.cards.current:SetText(string.format(L("Aktuelles Profil „%s“", "Current profile “%s”"), ns.DB.profileName),
            L("Einstellungen und neue Layouts kommen in dieses Profil. Vorhandene Layouts bleiben unverändert.",
                "Settings and new layouts go into this profile. Existing layouts stay as they are."),
            Setup.ProfileHasChanges() and "" or L("empfohlen", "recommended"))
        self.cards.newProfile:SetText(string.format(L("Neues Profil „%s“", "New profile “%s”"), Presets.NewProfileName(c.style)),
            L("Dein bisheriges Profil bleibt unberührt.", "Your current profile stays untouched."),
            Setup.ProfileHasChanges() and L("empfohlen", "recommended") or "")
        self.cards.current:SetSelected(c.target ~= "newProfile")
        self.cards.newProfile:SetSelected(c.target == "newProfile")
        local block = Setup.OverwriteRows(c)
        local fresh = c.target == "newProfile"
        self.overwrites = block
        self.blockTitle:SetShown(not fresh)
        self.blockEnd:SetShown(not fresh)
        self.unchanged:SetShown(fresh)
        for i = 1, #self.rows do
            self.rows[i]:SetText(block[i] and block[i].text or "")
            self.rows[i]:SetShown(not fresh and block[i] ~= nil)
        end
        self.blockEnd:ClearAllPoints()
        self.blockEnd:SetPoint("TOPLEFT", parent, "TOPLEFT", 372, -88 - #block * 22 - 6)
    end
    return step
end

Setup.steps[1], Setup.steps[2], Setup.steps[3] = styleStep, roleStep, summaryStep
