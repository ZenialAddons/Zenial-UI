local ADDON, ns = ...

local D, L, Presets, Setup = ns.D, ns.L, ns.Presets, ns.Setup
local Kit, Cards, Preview = ns.Config.Kit, ns.SetupCards, ns.SetupPreview

-- The six steps of the setup wizard. Every step is built on its first visit and returns { frame, Refresh }. A step
-- reads and changes only Setup.choice (through Setup.Choose); nothing here writes the database.

local function choice()
    return Setup.choice
end

local function key(c, style, mode, role)
    return (style or c.style) .. ":" .. (mode or c.mode) .. ":" .. (role or c.role)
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

-- 1. Style -------------------------------------------------------------------------------------------------------------

local STYLE_TEXT = {
    modern = L("Ausgewogen mit ruhigen Akzenten. Der Standard für alle Rollen.",
        "Balanced with calm accents. The default for every role."),
    minimal = L("Aufgeräumt: wenige, kleine Elemente und viel Platz für die Spielwelt.",
        "Tidy: few, small elements and maximum room for the world."),
    tactical = L("Fürs PvP: große Gegner-Castbars und klare Informationen.",
        "For PvP: large enemy castbars and clear information."),
    raid = L("Kompakt und dicht: Die Raidframes stehen im Mittelpunkt.",
        "Compact and dense: the raid frames take centre stage."),
    classic = L("Nah am Original, mit modernen Verbesserungen.", "Close to the original, with modern improvements."),
}

local function styleStep(parent)
    Cards.Heading(parent, L("Wähle einen Stil", "Choose a style"),
        L("Die Vorschau zeigt die Anordnung für deine Rolle und deinen Spielmodus.",
            "The preview shows the arrangement for your role and play mode."))
    local step = { frame = parent, cards = {} }
    for i, id in ipairs(Presets.STYLES) do
        local card = Cards.New(parent, { id = id, w = 152, h = 232, preview = { w = 140, h = 128, fill = true },
            onClick = pick("style", id) })
        card.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 165, -64)
        step.cards[id] = card
    end
    function step:Refresh()
        local c = choice()
        for _, id in ipairs(Presets.STYLES) do
            local card = self.cards[id]
            card:SetText(ns.Themes.presets[id].title, STYLE_TEXT[id])
            card:SetSelected(c.style == id)
            card.preview:Set(key(c, id), options(c, { sizeStep = c.sizeStep }))
        end
    end
    return step
end

-- 2. Role --------------------------------------------------------------------------------------------------------------

local ROLE_TEXT = {
    TANK = { L("Tank", "Tank"), "tank", L("Großes eigenes Leben, Bedrohung und Ziel des Ziels im Blick; defensive Abklingzeiten neben dir.",
        "Large own health with threat and target of target in view; defensive cooldowns next to you.") },
    HEALER = { L("Heiler", "Healer"), "healer", L("Gruppen- und Raidframes groß und nah an der Mitte; fehlendes Leben und Mana im Blick.",
        "Group and raid frames large and near the centre; missing health and mana in view.") },
    DAMAGER = { L("Schaden", "Damage"), "damage", L("Klassenressource, Procs und Abklingzeiten mittig; eigene Debuffs am Ziel gut sichtbar.",
        "Class resource, procs and cooldowns central; your own debuffs on the target easy to see.") },
}
Setup.ROLE_TEXT = ROLE_TEXT

local function roleStep(parent)
    Cards.Heading(parent, L("Welche Rolle spielst du?", "Which role do you play?"),
        L("Die Rolle bestimmt Anordnung und Gewichtung, nicht nur die Farben.",
            "The role changes arrangement and priority, not only the colours."))
    local step = { frame = parent, cards = {} }
    for i, id in ipairs(Presets.ROLES) do
        local card = Cards.New(parent, { id = id, w = 260, h = 190, icon = ROLE_TEXT[id][2], iconColor = id,
            onClick = pick("role", id) })
        card.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 276, -72)
        step.cards[id] = card
    end
    step.hint = Cards.Line(parent, 0, -290, 800, "body", "small", "muted")
    function step:Refresh()
        local c = choice()
        for _, id in ipairs(Presets.ROLES) do
            local card = self.cards[id]
            card:SetText(ROLE_TEXT[id][1], ROLE_TEXT[id][3], c.detectedRole == id and L("erkannt", "detected") or "")
            card:SetSelected(c.role == id)
        end
        self.hint:SetText(string.format(L("Erkannt: %s. Du kannst die Rolle später in den Einstellungen festlegen.",
            "Detected: %s. You can pin the role later in the settings."), ROLE_TEXT[c.detectedRole][1]))
    end
    return step
end

-- 3. Play mode ----------------------------------------------------------------------------------------------------------

local MODE_TEXT = {
    solo = { L("Solo / Leveln", "Solo / levelling"), "units", L("Kompakte Frames, Platz für Quests und Welt.",
        "Compact frames, room for quests and the world.") },
    party = { L("Gruppe / Dungeon", "Group / dungeon"), "group", L("Gruppenframes mit Rollen, Debuffs und Casts.",
        "Group frames with roles, debuffs and casts.") },
    raid = { L("Raid", "Raid"), "layout", L("Platzsparende Raidframes, ein kompaktes HUD.", "Space-saving raid frames and a compact HUD.") },
    pvp = { L("PvP", "PvP"), "pvp", L("Große Ziel-, Fokus- und Gegner-Castbars.", "Large target, focus and enemy castbars.") },
}
local MODES = { "solo", "party", "raid", "pvp" }

local function modeStep(parent)
    Cards.Heading(parent, L("Wie spielst du am häufigsten?", "How do you play most of the time?"),
        L("Dieses Layout ist zuerst aktiv. Alle vier Layouts werden angelegt.",
            "This layout is active first. All four layouts are created."))
    local step = { frame = parent, cards = {} }
    for i, id in ipairs(MODES) do
        local card = Cards.New(parent, { id = id, w = 192, h = 150, icon = MODE_TEXT[id][2], onClick = pick("mode", id) })
        card.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 207, -72)
        step.cards[id] = card
    end
    step.switch = Kit.Switch(parent)
    step.switch.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -250)
    step.switchTitle = Cards.Line(parent, 56, -250, 700, "strong", "label", "text")
    step.switchTitle:SetText(L("Layout automatisch an die Situation anpassen", "Adapt the layout to the situation automatically"))
    step.switchDesc = Cards.Line(parent, 56, -272, 700, "body", "small", "muted")
    step.switchDesc:SetText(L("Beim Wechsel zwischen Solo, Gruppe, Raid und PvP wird das passende Layout aktiv. Deine Layouts werden dabei nie verändert.",
        "Entering a group, a raid or PvP activates the matching layout. Your layouts are never changed by this."))
    function step:Refresh()
        local c = choice()
        for _, id in ipairs(MODES) do
            self.cards[id]:SetText(MODE_TEXT[id][1], MODE_TEXT[id][3])
            self.cards[id]:SetSelected(c.mode == id)
        end
        self.switch:Configure({ on = c.autoSwitch == true, onChange = function(value)
            Setup.Choose("autoSwitch", value)
        end })
    end
    return step
end

-- 4. Size and performance ----------------------------------------------------------------------------------------------------

local SIZE_TEXT = { { L("Klein", "Small"), "85 %" }, { L("Normal", "Normal"), "100 %" }, { L("Groß", "Large"), "115 %" },
    { L("Sehr groß", "Very large"), "130 %" } }
local PERF = { "performance", "balanced", "visual" }
local PERF_TEXT = {
    performance = { L("Performance", "Performance"), L("Keine Animationen und Schatten; für schwächere Rechner.",
        "No animations or shadows; for weaker machines.") },
    balanced = { L("Balanced", "Balanced"), L("Weiche Balken und Übergänge an Spieler und Ziel. Der Standard.",
        "Smooth bars and transitions on player and target. The default.") },
    visual = { L("Visual", "Visual"), L("Zusätzlich Leuchteffekte und Animationen überall.",
        "Adds glow effects and animations everywhere.") },
}

local function sizeStep(parent)
    Cards.Heading(parent, L("Größe der Bedienelemente", "Size of the controls"),
        L("Die Vorschau passt sich der Größe an.", "The preview follows the size."))
    local step = { frame = parent, sizes = {}, perf = {} }
    for i = 1, 4 do
        local card = Cards.New(parent, { id = i, w = 188, h = 66, onClick = pick("sizeStep", i) })
        card.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", ((i - 1) % 2) * 198, -64 - math.floor((i - 1) / 2) * 76)
        step.sizes[i] = card
    end
    step.perfTitle = Cards.Line(parent, 0, -230, 380, "strong", "label", "text")
    step.perfTitle:SetText(L("Leistungsprofil", "Performance profile"))
    for i, id in ipairs(PERF) do
        local card = Cards.New(parent, { id = id, w = 386, h = 56, onClick = pick("perfProfile", id) })
        card.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -254 - (i - 1) * 62)
        step.perf[id] = card
    end
    step.preview = Preview.New(parent, 400, 250)
    step.preview.frame:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -64)
    function step:Refresh()
        local c = choice()
        for i = 1, 4 do
            local card = self.sizes[i]
            card:SetText(SIZE_TEXT[i][1], SIZE_TEXT[i][2])
            card:SetSelected(c.sizeStep == i)
            card:SetEnabled(Presets.CheckChoice(c, i))
        end
        for _, id in ipairs(PERF) do
            self.perf[id]:SetText(PERF_TEXT[id][1], PERF_TEXT[id][2])
            self.perf[id]:SetSelected(c.perfProfile == id)
        end
        self.preview:Set(key(c), options(c, { labels = true }))
    end
    return step
end

-- 5. Screen --------------------------------------------------------------------------------------------------------------------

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
    ["21:9"] = { L("21:9", "21:9"), L("Etwas breiter; die wichtigsten Elemente bleiben nah beieinander.",
        "A little wider; the key elements stay close together.") },
    full = { L("Volle Breite", "Full width"), L("Das HUD nutzt den ganzen Bildschirm; Elemente liegen weit auseinander.",
        "The HUD uses the whole screen; elements sit far apart.") },
}
local HUD_IDS = { "16:9", "21:9", "full" }

local function screenStep(parent)
    Cards.Heading(parent, L("Dein Bildschirm", "Your screen"),
        L("Die Oberfläche passt sich der Auflösung an.", "The interface adapts to the resolution."))
    local step = { frame = parent, cards = {} }
    step.info = Cards.Line(parent, 0, -64, 800, "strong", "label", "text")
    step.text = Cards.Line(parent, 0, -88, 800, "body", "body", "muted")
    for i, id in ipairs(HUD_IDS) do
        local card = Cards.New(parent, { id = id, w = 260, h = 210, preview = { w = 236, h = 88 }, onClick = pick("hudAspect", id) })
        card.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 276, -124)
        step.cards[id] = card
    end
    step.preview = Preview.New(parent, 420, 236)
    step.preview.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -124)
    function step:Refresh()
        local c = choice()
        local wide = Setup.IsWide(c.width, c.height)
        self.info:SetText(string.format(L("Erkannt: %d × %d, Seitenverhältnis %s", "Detected: %d × %d, aspect ratio %s"),
            c.width, c.height, Setup.AspectName(c.width, c.height)))
        if wide then
            self.text:SetText(L("Dein Bildschirm ist breiter als 16:9. Wähle, wie breit das HUD sein soll.",
                "Your screen is wider than 16:9. Choose how wide the HUD should be."))
        else
            self.text:SetText(L("Das passt: Die Oberfläche nutzt die ganze Breite, hier ist nichts einzustellen.",
                "That fits: the interface uses the whole width, nothing to set here."))
        end
        for _, id in ipairs(HUD_IDS) do
            local card = self.cards[id]
            card.frame:SetShown(wide)
            if wide then
                card:SetText(HUD_TEXT[id][1], HUD_TEXT[id][2])
                card:SetSelected(c.hudAspect == id)
                card.preview:Set(key(c), options(c, { hudAspect = id }))
            end
        end
        self.preview.frame:SetShown(not wide)
        if not wide then
            self.preview:Set(key(c), options(c, { labels = true }))
        end
    end
    return step
end

-- 6. Summary -----------------------------------------------------------------------------------------------------------------------

local function summaryStep(parent)
    Cards.Heading(parent, L("Zusammenfassung", "Summary"),
        L("Mit „Fertig“ wird alles angelegt. Bis dahin bleibt dein Interface unverändert.",
            "“Finish” creates everything. Until then your interface stays as it is."))
    local step = { frame = parent, lines = {}, cards = {}, previews = {}, captions = {} }
    for i = 1, 8 do
        step.lines[i] = Cards.Line(parent, 0, -62 - (i - 1) * 20, 330, "body", "body", "text")
    end
    for i, id in ipairs({ "current", "newProfile" }) do
        local card = Cards.New(parent, { id = id, w = 330, h = 76, onClick = pick("target", id) })
        card.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -240 - (i - 1) * 86)
        step.cards[id] = card
    end
    for i, situation in ipairs(Presets.SITUATIONS) do
        local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
        local pv = Preview.New(parent, 236, 126)
        pv.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 356 + col * 246, -62 - row * 156)
        step.previews[situation] = pv
        local cap = Cards.Line(parent, 356 + col * 246, -62 - row * 156 - 130, 236, "body", "tiny", "muted")
        step.captions[situation] = cap
    end
    step.cautious = Kit.Switch(parent)
    step.cautious.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 356, -372)
    step.cautiousTitle = Cards.Line(parent, 412, -372, 400, "strong", "label", "text")
    step.cautiousTitle:SetText(L("Vorsichtiger Start", "Cautious start"))
    step.cautiousDesc = Cards.Line(parent, 412, -394, 400, "body", "small", "muted")
    step.cautiousDesc:SetText(L("Aktionsleisten, Gruppenframes, Namensplaketten sowie Buffs und Debuffs bleiben vorerst bei der Blizzard-Oberfläche; im Dashboard schaltest du sie jederzeit ein.",
        "Action bars, group frames, nameplates and buffs/debuffs stay with the Blizzard interface for now; you can switch them on at any time on the dashboard."))
    function step:Refresh()
        local c = choice()
        local names = Presets.LayoutNames()
        local titles = {}
        for _, id in ipairs(Presets.CautiousModules()) do
            titles[#titles + 1] = ns.Modules.Get(id).title
        end
        local mode = MODE_TEXT[c.mode][1]
        local hud = c.hudAspect == "full" and HUD_TEXT.full[1] or c.hudAspect
        local rows = {
            string.format(L("Stil: %s", "Style: %s"), ns.Themes.presets[c.style].title),
            string.format(L("Rolle: %s", "Role: %s"), ROLE_TEXT[c.role][1]),
            string.format(L("Spielmodus: %s", "Play mode: %s"), mode),
            string.format(L("Größe: %s", "Size: %s"), SIZE_TEXT[c.sizeStep][1]),
            string.format(L("Leistung: %s", "Performance: %s"), PERF_TEXT[c.perfProfile][1]),
            string.format(L("HUD-Breite: %s", "HUD width: %s"), hud),
            c.autoSwitch and L("Automatischer Layoutwechsel: an", "Automatic layout switch: on")
                or L("Automatischer Layoutwechsel: aus", "Automatic layout switch: off"),
            c.cautious and string.format(L("Bleibt bei Blizzard: %s", "Stays with Blizzard: %s"), table.concat(titles, ", "))
                or L("Vorsichtiger Start: aus", "Cautious start: off"),
        }
        for i = 1, #rows do
            self.lines[i]:SetText(rows[i])
        end
        self.cautious:Configure({ on = c.cautious == true, onChange = function(value)
            Setup.Choose("cautious", value)
        end })
        self.cards.current:SetText(string.format(L("Aktuelles Profil „%s“", "Current profile “%s”"), ns.DB.profileName),
            L("Einstellungen und neue Layouts kommen in dieses Profil. Vorhandene Layouts bleiben unverändert.",
                "Settings and new layouts go into this profile. Existing layouts stay as they are."),
            Setup.ProfileHasChanges() and "" or L("empfohlen", "recommended"))
        self.cards.newProfile:SetText(string.format(L("Neues Profil „%s“", "New profile “%s”"), Presets.NewProfileName(c.style)),
            L("Dein bisheriges Profil bleibt unberührt.", "Your current profile stays untouched."),
            Setup.ProfileHasChanges() and L("empfohlen", "recommended") or "")
        self.cards.current:SetSelected(c.target ~= "newProfile")
        self.cards.newProfile:SetSelected(c.target == "newProfile")
        for _, situation in ipairs(Presets.SITUATIONS) do
            self.previews[situation]:Set(key(c, nil, situation), options(c))
            self.captions[situation]:SetText(names[situation])
        end
    end
    return step
end

Setup.steps[1], Setup.steps[2], Setup.steps[3] = styleStep, roleStep, modeStep
Setup.steps[4], Setup.steps[5], Setup.steps[6] = sizeStep, screenStep, summaryStep
