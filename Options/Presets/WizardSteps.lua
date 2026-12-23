local ADDON, ns = ...

local D, L, Presets, Setup = ns.D, ns.L, ns.Presets, ns.Setup
local Kit, Cards, Preview = ns.Config.Kit, ns.SetupCards, ns.SetupPreview

-- The steps of the setup wizard: the look and the arrangement (with the large preview), the check before saving. The
-- steps of the details (WizardScreen.lua, WizardModules.lua) register themselves between them and show after "Anpassen".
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
-- the "raid" arrangement is the template that puts the raid frames at the centre. One sentence each: what it is good for.
local STYLE_TEXT = {
    modern = L("Ausgewogen für jede Rolle: alles Wichtige nah an der Mitte.",
        "Balanced for every role: everything important near the centre."),
    minimal = L("Wenige, kleine Elemente und viel Platz für die Spielwelt.",
        "Few, small elements and plenty of room for the world."),
    tactical = L("Fürs PvP: große Gegner-Castbars und hoher Kontrast.",
        "For PvP: large enemy cast bars and high contrast."),
    raid = L("Für Heiler und Raids: die Raidframes stehen im Mittelpunkt.",
        "For healers and raids: the raid frames take centre stage."),
    classic = L("Nah an der bekannten Blizzard-Anordnung, mit Verbesserungen.",
        "Close to the familiar Blizzard arrangement, with improvements."),
}
Setup.STYLE_TEXT = STYLE_TEXT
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

local CW, CH = Setup.CONTENT_W, Setup.CONTENT_H -- 1392 x 716
-- 1. the design: the large preview of the middle of the screen on the left, the tiles of the designs on the right
local DESIGN_W = 548 -- two columns of tiles, each with the player frame of its design at the size of the game
local DESIGN_X = CW - DESIGN_W
local TILE_GAP = 8
local TILE_W = math.floor((DESIGN_W - TILE_GAP) / 2)
local TILE_H_MAX = 112
local TILE_TOP = 86
local TILE_TITLE = 26 -- the title row of a tile; the frame sits below it
local ROLE_H = 90 -- the role: title, buttons and the detected role
local QUICK_STAGE_W = DESIGN_X - 24
local QUICK_STAGE_H = CH - 58 - 26
-- 2. the arrangement: the large preview of the whole screen, the templates beside it
local STAGE_H, STAGE_Y = 548, 88
local STAGE_W = math.floor(STAGE_H * 16 / 9)
local SIDE_X = STAGE_W + 24 -- the column of the templates
local SIDE_W = CW - SIDE_X
local ARRANGE_H, ARRANGE_GAP = 56, 6
local SWATCH_H = 12 -- the swatch of a design in its tile while the real frame is not there yet (in combat)

function Setup.ViewNames()
    return { solo = L("Solo", "Solo"), party = L("Gruppe", "Party"), dungeon = L("Dungeon", "Dungeon"),
        raid25 = L("Raid 25", "Raid 25"), raid40 = L("Raid 40", "Raid 40"), pvp = L("PvP", "PvP") }
end

local function situationNames()
    return { solo = L("Solo", "Solo"), party = L("Gruppe", "Party"), raid = L("Raid", "Raid"), pvp = L("PvP", "PvP") }
end

-- The buttons above a preview: the situations and the roles of the example. Returns { situations, roles } (Kit buttons).
function Setup.ViewButtons(parent)
    local out = { situations = {}, roles = {} }
    for i = 1, #Setup.VIEW_SITUATIONS do
        out.situations[i] = Kit.Button(parent)
    end
    for i = 1, #Presets.ROLES do
        out.roles[i] = Kit.Button(parent)
    end
    return out
end

-- Places and labels the buttons of Setup.ViewButtons in one row from (x, y), the roles ending at `right`. `set(field, value)`
-- changes the view; `view` = { situation, role }.
function Setup.ConfigureView(buttons, parent, x, y, right, view, set)
    local names = Setup.ViewNames()
    local at = x
    for i, id in ipairs(Setup.VIEW_SITUATIONS) do
        local b = buttons.situations[i]
        b:Configure({ label = names[id], primary = view.situation == id, run = function()
            set("situation", id)
        end })
        b.frame:ClearAllPoints()
        b.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", at, y)
        at = at + b.frame:GetWidth() + 4
    end
    local roleRight = right
    for i = #Presets.ROLES, 1, -1 do
        local role = Presets.ROLES[i]
        local b = buttons.roles[i]
        b:Configure({ label = ns.Names.Role(role), primary = view.role == role, run = function()
            set("role", role)
        end })
        b.frame:ClearAllPoints()
        b.frame:SetPoint("TOPRIGHT", parent, "TOPLEFT", roleRight, y)
        roleRight = roleRight - b.frame:GetWidth() - 4
    end
end

-- The sentence under the preview: which layout the example uses and why.
function Setup.ViewHint(c, plan, view)
    local role = view.role or c.role
    for _, e in ipairs(plan.exceptions or {}) do
        if e.role == role then
            return string.format(L("%s verwenden ein eigenes Layout „%s“. Es entsteht mit „Fertig“ aus deinem Standard.",
                "%s use an own layout “%s”. It is made from your default with “Finish”."), ns.Names.Role(role), e.name)
        end
    end
    -- an exception of the profile that applies after "Fertig": the planned mapping (plan.mapping), not today's. A requested
    -- exception switches the evaluation on (Layout.Effective with opts.mapping); earlier entries that were switched off then
    -- apply again only when the choice keeps them, otherwise they are set to the default (plan.mapping.cleared).
    local m = plan.mapping or {}
    if not plan.fresh and plan.mode == "default" and ns.Layout and ns.Layout.Effective and #(m.cleared or {}) == 0 then
        local g = Setup.VIEW_GEO[view.situation] or Setup.VIEW_GEO.solo
        local name, reason = ns.Layout.Effective(g[1], role, m.enabled and { mapping = true } or nil)
        if reason and reason.kind ~= "default" and reason.kind ~= "fallback" and name ~= plan.layout.name then
            local back = false
            for _, e in ipairs(m.dormant or {}) do
                back = back or e.path == reason.path
            end
            if back then
                return string.format(L("Hier gilt dann wieder dein Layout „%s“. Alles andere verwendet dein Standardlayout.",
                    "Your layout “%s” applies here again. Everything else uses your default layout."), name)
            end
            return string.format(L("Hier gilt weiter dein Layout „%s“. Alles andere verwendet dein Standardlayout.",
                "Your layout “%s” keeps applying here. Everything else uses your default layout."), name)
        end
    end
    if plan.mode == "layout" then
        return string.format(L("Wird als eigenes Layout „%s“ gespeichert. Dein Standard bleibt.",
            "Saved as an own layout “%s”. Your default stays."), plan.layout.name)
    end
    return L("Verwendet dein Standardlayout: ein Layout für jede Situation und Rolle.",
        "Uses your default layout: one layout for every situation and role.")
end

-- What "KennoBes Einstellungen" takes over, in one sentence.
function Setup.OwnerText()
    local n = 0
    for _ in pairs(Presets.OwnerModules and Presets.OwnerModules() or {}) do
        n = n + 1
    end
    return string.format(L("Übernimmt Design „%s“, Schrift, Farben, Frames, Namensplaketten und %d Modulschalter. Was du selbst wählst, bleibt.",
        "Takes the design “%s”, font, colours, frames, nameplates and %d module switches. What you choose yourself stays."),
        Setup.DesignTitle(Presets.OWNER_DESIGN), n)
end

-- The roles the class of the choice can take (Situation.PossibleRoles), the chosen one always among them. The first step
-- offers the role only when there is more than one.
function Setup.ChoiceRoles(c)
    local S = ns.Situation
    local possible = S and S.PossibleRoles and S.PossibleRoles(c and c.class) or Presets.ROLES
    local out, found = {}, false
    for _, role in ipairs(possible) do
        out[#out + 1] = role
        found = found or (c ~= nil and role == c.role)
    end
    if c and not found and Presets.isRole[c.role] then
        out[#out + 1] = c.role
    end
    return out
end

-- The role of the choice (one decision: the role settings, the role of every example of the preview).
function Setup.ChooseRole(role)
    if not (Setup.choice and Presets.isRole[role]) then
        return
    end
    Setup.view = Setup.view or {}
    Setup.view.role = role
    Setup.Choose("role", role)
end

-- The view of the first step: the situation of the game, the role of the choice.
function Setup.QuickView()
    local c = Setup.choice
    local view = Setup.view or {}
    return { situation = view.situation or "solo", role = c and c.role or view.role }
end

-- The sentence under the preview of the middle of the screen: at game size or smaller, and where the whole arrangement is.
function Setup.QuickHint(stage)
    if stage and (stage.scale or 0) >= 0.99 then
        return L("Die Bildmitte in Spielgröße. Die ganze Anordnung findest du unter „Anpassen“.",
            "The middle of the screen at game size. The whole arrangement is under “Customise”.")
    end
    return L("Die Bildmitte, verkleinert. Die ganze Anordnung findest du unter „Anpassen“.",
        "The middle of the screen, scaled down. The whole arrangement is under “Customise”.")
end

-- The player frame of the plan (Presets.Geometry): its size and scale, the size the tiles draw it at.
local function playerItem(geo)
    local it = geo and geo.items and geo.items.player
    if it and (it.w or 0) > 0 and (it.h or 0) > 0 then
        return it
    end
    local cfg = ns.UnitFrames and ns.UnitFrames.db and ns.UnitFrames.db.player
    return { w = cfg and cfg.width or 240, h = cfg and cfg.height or 52, scale = 1 }
end

local function styleStep(parent)
    Cards.Heading(parent, L("Dein Design", "Your design"),
        L("Wähle, wie dein Interface aussieht. Alles andere ist eingestellt und lässt sich unter „Anpassen“ ändern.",
            "Choose how your interface looks. Everything else is set and can be changed under “Customise”."))
    local step = { frame = parent, cards = {}, designs = ns.VisualDesigns.List(), roleButtons = {} }
    step.hint = Cards.Line(parent, 0, -(58 + QUICK_STAGE_H + 8), QUICK_STAGE_W, "body", "small", "muted")
    step.hint:SetWordWrap(false)

    -- the designs: a tile each with the player frame of the design at the size of the game
    step.designTitle = Cards.Line(parent, DESIGN_X, -62, 200, "strong", "label", "text")
    step.designTitle:SetText(L("Design", "Design"))
    step.look = Kit.Button(parent)
    step.look.frame:SetPoint("TOPRIGHT", parent, "TOPLEFT", CW, -54)
    local roles = Setup.ChoiceRoles(choice())
    step.roleShown = #roles > 1
    local n = #step.designs
    local rows = math.ceil(n / 2)
    local room = CH - TILE_TOP - (step.roleShown and ROLE_H + 8 or 0)
    local tileH = math.min(TILE_H_MAX, math.floor((room + TILE_GAP) / math.max(rows, 1)) - TILE_GAP)
    step.tileH = tileH
    step.frameRoom = { w = TILE_W - 20, h = tileH - TILE_TITLE - 8 }
    for i, def in ipairs(step.designs) do
        local card = Cards.New(parent, { id = def.id, w = TILE_W, h = tileH, tile = true, swatch = SWATCH_H,
            onClick = pick("visualDesign", def.id) })
        local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
        card.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", DESIGN_X + col * (TILE_W + TILE_GAP),
            -TILE_TOP - row * (tileH + TILE_GAP))
        card.title:ClearAllPoints()
        card.title:SetPoint("TOPLEFT", card.frame, "TOPLEFT", 10, -8)
        card.title:SetPoint("TOPRIGHT", card.frame, "TOPRIGHT", -26, -8)
        card.mark:ClearAllPoints()
        card.mark:SetPoint("TOPRIGHT", card.frame, "TOPRIGHT", -8, -8)
        local holder = CreateFrame("Frame", nil, card.frame)
        holder:SetPoint("TOPLEFT", card.frame, "TOPLEFT", 10, -TILE_TITLE)
        holder:SetPoint("BOTTOMRIGHT", card.frame, "BOTTOMRIGHT", -10, 8)
        holder:EnableMouse(false)
        card.holder = holder
        card.sample = ns.SetupStage.NewFrameSample(holder)
        card.swatch.frame:ClearAllPoints()
        card.swatch.frame:SetPoint("LEFT", holder, "LEFT", 0, 0)
        step.cards[def.id] = card
    end
    -- the role: only for a class that can take more than one; the detected one is preselected
    local roleY = TILE_TOP + rows * (tileH + TILE_GAP) + 4
    step.roleTitle = Cards.Line(parent, DESIGN_X, -roleY, 200, "strong", "label", "text")
    step.roleTitle:SetText(L("Rolle", "Role"))
    for i = 1, #Presets.ROLES do
        step.roleButtons[i] = Kit.Button(parent)
    end
    step.roleDesc = Cards.Line(parent, DESIGN_X, -(roleY + 56), DESIGN_W, "body", "small", "muted")
    step.roleDesc:SetWordWrap(false)
    step.roleY = roleY

    function step:Refresh()
        local c = choice()
        local plan = Setup.Plan()
        local view = Setup.QuickView()
        self.stage = Setup.ShowStage(parent, 0, -58, QUICK_STAGE_W, QUICK_STAGE_H, true, view, true)
        self.preview = self.stage.blocks
        self.hint:SetText(plan.ok and Setup.QuickHint(self.stage) or Setup.PlanProblem(plan))
        Kit.SetColor(self.hint, plan.ok and "muted" or "warning")
        -- the faction design is shown as the design it resolves to
        local shown = ns.VisualDesigns.Resolved(c.visualDesign)
        local geo = self.stage.geo
        local it = playerItem(geo)
        for _, def in ipairs(self.designs) do
            local card = self.cards[def.id]
            card:SetText(def.title)
            card:SetSelected(shown == def.id)
            local drawn = card.sample:Set(def.id, it, self.frameRoom.w, self.frameRoom.h)
            card.swatch.frame:SetShown(not drawn)
            if not drawn then
                card.swatch:Set(def.id)
            end
        end
        self.look:Configure({ label = L("Design ansehen", "View design"), run = function()
            Setup.OpenDesignView()
        end })
        -- the role
        local roles = Setup.ChoiceRoles(c)
        local showRole = self.roleShown and #roles > 1
        self.roleTitle:SetShown(showRole)
        self.roleDesc:SetShown(showRole)
        local x = DESIGN_X
        for i, b in ipairs(self.roleButtons) do
            local role = roles[i]
            b.frame:SetShown(showRole and role ~= nil)
            if showRole and role then
                b:Configure({ label = ns.Names.Role(role), width = 120, primary = c.role == role, run = function()
                    Setup.ChooseRole(role)
                end })
                b.frame:ClearAllPoints()
                b.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -(self.roleY + 22))
                x = x + b.frame:GetWidth() + 6
            end
        end
        self.roleDesc:SetText(showRole and string.format(L("Erkannt: %s (%s).", "Detected: %s (%s)."),
            ns.Names.Role(c.detectedRole), Kit.RoleSource()) or "")
    end

    function step:Release()
        for _, card in pairs(self.cards) do
            card.sample:Release()
        end
    end
    return step
end

-- 2. The arrangement (after "Anpassen") -----------------------------------------------------------------------------------------

-- True when the own layout for healers is offered: the class can heal, the role is the healer, or it is on.
local function healerOffered(c)
    if c.exceptions and c.exceptions.HEALER ~= nil or c.role == "HEALER" then
        return true
    end
    for _, role in ipairs(Setup.ChoiceRoles(c)) do
        if role == "HEALER" then
            return true
        end
    end
    return false
end
Setup.HealerOffered = healerOffered

local function arrangeStep(parent)
    Cards.Heading(parent, L("Anordnung", "Arrangement"),
        L("Wo die Elemente auf dem Bildschirm stehen. Ein Layout gilt für jede Situation und Rolle.",
            "Where the elements sit on the screen. One layout applies to every situation and role."))
    local step = { frame = parent, arrangement = {}, view = { situations = {} }, zoom = {} }
    for i = 1, #Setup.VIEW_SITUATIONS do
        step.view.situations[i] = Kit.Button(parent)
    end
    for i = 1, 2 do
        step.zoom[i] = Kit.Button(parent)
    end
    step.hint = Cards.Line(parent, 0, -(STAGE_Y + STAGE_H + 8), STAGE_W, "body", "small", "muted")

    -- the column of the templates, then the own layout for healers and the settings of the owner
    step.arrangeTitle = Cards.Line(parent, SIDE_X, -58, SIDE_W, "strong", "label", "text")
    step.arrangeTitle:SetText(L("Vorlage", "Template"))
    for i, id in ipairs(Presets.STYLES) do
        local card = Cards.New(parent, { id = id, w = SIDE_W, h = ARRANGE_H, mark = true, onClick = pick("style", id) })
        card.title:ClearAllPoints()
        card.title:SetPoint("TOPLEFT", card.frame, "TOPLEFT", 12, -7)
        card.title:SetPoint("TOPRIGHT", card.frame, "TOPRIGHT", -26, -7)
        card.desc:ClearAllPoints()
        card.desc:SetPoint("TOPLEFT", card.frame, "TOPLEFT", 12, -25)
        card.desc:SetPoint("TOPRIGHT", card.frame, "TOPRIGHT", -12, -25)
        card.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", SIDE_X, -80 - (i - 1) * (ARRANGE_H + ARRANGE_GAP))
        step.arrangement[id] = card
    end
    local switchY = 80 + #Presets.STYLES * (ARRANGE_H + ARRANGE_GAP) + 14
    step.healer = Kit.Switch(parent)
    step.healer.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", SIDE_X, -switchY)
    step.healerLabel = Cards.Line(parent, SIDE_X + 40, -(switchY + 2), SIDE_W - 40, "strong", "body", "text")
    step.healerLabel:SetText(L("Eigenes Layout für Heiler", "Own layout for healers"))
    step.healerDesc = Cards.Line(parent, SIDE_X + 40, -(switchY + 20), SIDE_W - 40, "body", "small", "muted")
    step.healerDesc:SetText(L("Entsteht mit „Fertig“ als Kopie deines Standards.", "Made from your default with “Finish”."))
    step.healerY = switchY
    step.owner = Kit.Switch(parent)
    step.ownerLabel = Cards.Line(parent, SIDE_X + 40, 0, SIDE_W - 40, "strong", "body", "text")
    step.ownerLabel:SetText(L("KennoBes Einstellungen", "KennoBe's settings"))
    step.ownerDesc = Cards.Line(parent, SIDE_X + 40, 0, SIDE_W - 40, "body", "small", "muted")
    step.ownerDesc:SetWordWrap(true)

    function step:Refresh()
        local c = choice()
        local plan = Setup.Plan()
        local view = Setup.view
        local names = Setup.ViewNames()
        local at = 0
        for i, id in ipairs(Setup.VIEW_SITUATIONS) do
            local b = self.view.situations[i]
            b:Configure({ label = names[id], primary = view.situation == id, run = function()
                Setup.SetView("situation", id)
            end })
            b.frame:ClearAllPoints()
            b.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", at, -56)
            at = at + b.frame:GetWidth() + 4
        end
        local middle = view.zoom == "middle"
        local right = STAGE_W
        for i = 2, 1, -1 do
            local id = i == 1 and "screen" or "middle"
            local b = self.zoom[i]
            b:Configure({ label = i == 1 and L("Ganzer Bildschirm", "Whole screen") or L("Bildmitte", "Middle"),
                primary = (id == "middle") == middle, run = function()
                    Setup.SetView("zoom", id)
                end })
            b.frame:ClearAllPoints()
            b.frame:SetPoint("TOPRIGHT", parent, "TOPLEFT", right, -56)
            right = right - b.frame:GetWidth() - 4
        end
        self.stage = Setup.ShowStage(parent, 0, -STAGE_Y, STAGE_W, STAGE_H, true, nil, middle)
        self.preview = self.stage.blocks
        self.hint:SetText(plan.ok and Setup.ViewHint(c, plan, view) or Setup.PlanProblem(plan))
        Kit.SetColor(self.hint, plan.ok and "muted" or "warning")
        for _, id in ipairs(Presets.STYLES) do
            local card = self.arrangement[id]
            card:SetText(ARRANGE_NAME[id], STYLE_TEXT[id])
            card:SetSelected(c.style == id)
        end
        -- the own layout for healers (a class that can heal), then the settings of the owner
        local healerOn = c.exceptions ~= nil and c.exceptions.HEALER ~= nil
        local offer = healerOffered(c)
        self.healer.frame:SetShown(offer)
        self.healerLabel:SetShown(offer)
        self.healerDesc:SetShown(offer)
        self.healer:Configure({ on = healerOn, enabled = c.apply ~= "layout", onChange = function(value)
            Setup.SetHealerLayout(value)
        end })
        local y = offer and self.healerY + 60 or self.healerY
        self.owner.frame:ClearAllPoints()
        self.owner.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", SIDE_X, -y)
        self.ownerLabel:ClearAllPoints()
        self.ownerLabel:SetPoint("TOPLEFT", parent, "TOPLEFT", SIDE_X + 40, -(y + 2))
        self.ownerDesc:ClearAllPoints()
        self.ownerDesc:SetPoint("TOPLEFT", parent, "TOPLEFT", SIDE_X + 40, -(y + 20))
        self.owner:Configure({ on = c.owner == true, onChange = function(value)
            Setup.SetOwner(value)
        end })
        self.ownerDesc:SetText(Setup.OwnerText())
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
    }
    -- the layout: one for every situation and role (or an own one the default does not use)
    local lay = plan.layout
    if lay and plan.mode == "layout" then
        rows[#rows + 1] = string.format(L("Layout: „%s“ (eigenes)", "Layout: “%s” (own)"), lay.name)
    elseif lay then
        rows[#rows + 1] = string.format(L("Layout: „%s“ für alles", "Layout: “%s” for everything"), lay.name)
    end
    for _, e in ipairs(plan.exceptions or {}) do
        rows[#rows + 1] = string.format(L("%s: eigenes Layout „%s“", "%s: own layout “%s”"), ns.Names.Role(e.role), e.name)
    end
    if c.owner == true then
        table.insert(rows, 1, L("KennoBes Einstellungen: als Startwerte", "KennoBe's settings: as start values"))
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
            -- the whole list; the step shortens it to "…, X und 3 weitere" where it does not fit (Setup.FitChanged)
            rows[#rows + 1] = string.format(L("Geändert: %s", "Changed: %s"), table.concat(titles, ", "))
            rows.changed = { index = #rows, titles = titles }
        end
    end
    return rows
end

-- The caption under the HUD preview: design, the role and situation of the example, modules (of the plan) and Smart Layout.
function Setup.PreviewCaption(c, plan)
    plan = plan or Presets.Plan(c)
    local view = Setup.view or {}
    local on = plan.modules and plan.modules.on or 0
    return Kit.Short(string.format(L("%s · %s · %s · %d Module · Smart Layout %s", "%s · %s · %s · %d modules · Smart Layout %s"),
        c.visualDesign and Setup.DesignTitle(c.visualDesign) or "-", ns.Names.Role(view.role or c.role),
        Setup.ViewNames()[view.situation] or "-", on, Setup.SmartText(c.smart)), 80)
end

-- The names of the elements in the warnings of the room check: the names of the layout editor (Preview.ItemName).
local function itemName(id)
    return Preview.ItemName(id) or L("Ein Element", "An element")
end

-- The warnings of the room check (plan.problems, they do not stop the setup) as short sentences for the player, one per pair
-- of elements, at most `limit` (a last line counts the rest).
function Setup.ProblemLines(plan, limit)
    limit = limit or 3
    local out, seen, rest = {}, {}, 0
    for _, code in ipairs(plan.problems or {}) do
        local kind, a, b = string.match(code, "^(%a+):([%w_]+)/?([%w_]*)")
        if kind then
            local key = kind .. ":" .. itemName(a) .. "/" .. (b ~= "" and itemName(b) or "")
            if not seen[key] then
                seen[key] = true
                local text
                if kind == "overlap" and b ~= "" then
                    text = string.format(L("%s und %s können sich überlagern.", "%s and %s may overlap."), itemName(a), itemName(b))
                elseif kind == "outside" then
                    text = string.format(L("%s ragt über den Bildschirmrand.", "%s reaches past the edge of the screen."),
                        itemName(a))
                else
                    text = string.format(L("%s steht nicht an seinem freien Platz.", "%s is not at its free place."), itemName(a))
                end
                if #out < limit then
                    out[#out + 1] = text
                else
                    rest = rest + 1
                end
            end
        end
    end
    if rest > 0 then
        out[#out + 1] = string.format(L("… und %d weitere Stellen.", "… and %d more places."), rest)
    end
    return out
end

-- The line of the changed modules within `width`: as many names as fit, then "und N weitere". Returns the text and whether
-- names were left out (the full list is then the tooltip of the line).
function Setup.FitChanged(fs, titles, width)
    local prefix = L("Geändert: %s", "Changed: %s")
    for k = #titles, 1, -1 do
        local shown = {}
        for i = 1, k do
            shown[i] = titles[i]
        end
        local text = table.concat(shown, ", ")
        if k < #titles then
            text = string.format(L("%s und %d weitere", "%s and %d more"), text, #titles - k)
        end
        text = string.format(prefix, text)
        fs:SetText(text)
        if fs:GetStringWidth() <= width or k == 1 then
            return text, k < #titles
        end
    end
    return fs:GetText(), false
end

local LINES = 14 -- the settings of the owner, design, arrangement, density, role, layout, exceptions, Smart Layout, modules, size, font, portrait, performance level, HUD width, changed modules
local LINE_COLUMNS, LINE_H = 2, 19
local ROWS = 8
local CREATE_ROWS = 3
local PROBLEM_ROWS = 4
local ROW_H = 20
local LEFT_W = 540
local RIGHT_X = LEFT_W + 24
local RIGHT_W = CW - RIGHT_X
local SUM_STAGE_H = 420

-- The line of the target card of the current profile: who uses it and whether it holds own changes of the player.
function Setup.ProfileState()
    local name = ns.DB.profileName
    local users = ns.DB.UsedBy(name)
    local saved = ZenialUIDB and ZenialUIDB.profiles and ZenialUIDB.profiles[name]
    local layouts = 0
    for _ in pairs(type(saved) == "table" and type(saved.layouts) == "table" and saved.layouts or {}) do
        layouts = layouts + 1
    end
    local text
    if Setup.ProfileHasChanges() then
        text = layouts > 0 and string.format(L("Hat eigene Anpassungen und %d Layout(s). Die Werte unten werden ersetzt.",
            "Holds own changes and %d layout(s). The values listed are replaced."), layouts)
            or L("Hat eigene Anpassungen. Die Werte unten werden ersetzt.", "Holds own changes. The values listed are replaced.")
    else
        text = L("Noch unverändert: Die Einrichtung schreibt hier hinein.", "Not changed yet: the setup writes into it.")
    end
    if users > 1 then
        text = text .. string.format(L(" Gilt für %d Charaktere.", " Applies to %d characters."), users)
    end
    return text
end

local function summaryStep(parent)
    Cards.Heading(parent, L("Prüfen und fertig", "Check and finish"),
        L("Mit „Fertig“ wird alles angelegt. Vorher wird nichts gespeichert.",
            "“Finish” creates everything. Nothing is saved before."))
    local step = { frame = parent, lines = {}, cards = {}, rows = {}, createRows = {}, problems = {} }
    step.targetTitle = Cards.Line(parent, 0, -58, LEFT_W, "strong", "label", "text")
    step.targetTitle:SetText(L("Zielprofil", "Target profile"))
    for i, id in ipairs({ "current", "newProfile" }) do
        local card = Cards.New(parent, { id = id, w = LEFT_W, h = 62, mark = true, onClick = pick("target", id) })
        card.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -80 - (i - 1) * 68)
        step.cards[id] = card
    end
    local blockY = -80 - 2 * 68 - 10
    step.blockTitle = Cards.Line(parent, 0, blockY, LEFT_W, "strong", "label", "text")
    step.blockTitle:SetText(L("Das wird überschrieben", "This will be overwritten"))
    for i = 1, ROWS do
        step.rows[i] = Cards.Line(parent, 12, blockY - 22 - (i - 1) * ROW_H, LEFT_W - 12, "body", "body", "text")
        step.rows[i]:SetWordWrap(false)
    end
    step.blockEnd = Cards.Line(parent, 12, blockY - 22 - ROWS * ROW_H - 6, LEFT_W - 12, "body", "small", "muted")
    step.blockEnd:SetText(L("Vorhandene Layouts und Profile bleiben erhalten.", "Existing layouts and profiles stay."))
    step.createTitle = Cards.Line(parent, 0, blockY, LEFT_W, "strong", "label", "text")
    step.createTitle:SetText(L("Das wird angelegt", "This will be created"))
    for i = 1, CREATE_ROWS do
        step.createRows[i] = Cards.Line(parent, 12, blockY, LEFT_W - 12, "body", "body", "text")
        step.createRows[i]:SetWordWrap(false)
    end
    -- earlier exceptions that were switched off: a new one would switch them on again; one choice keeps or drops them
    step.keep = Kit.Switch(parent)
    step.keepLabel = Cards.Line(parent, 40, blockY, LEFT_W - 40, "strong", "body", "text")
    step.keepLabel:SetText(L("Frühere Ausnahmen behalten", "Keep earlier exceptions"))
    step.keepDesc = Cards.Line(parent, 40, blockY, LEFT_W - 40, "body", "small", "muted")
    step.keepDesc:SetWordWrap(true)
    step.problemTitle = Cards.Line(parent, 0, blockY, LEFT_W, "strong", "label", "warning")
    step.problemTitle:SetText(L("Bitte beachten", "Please note"))
    for i = 1, PROBLEM_ROWS do
        step.problems[i] = Cards.Line(parent, 12, blockY, LEFT_W - 12, "body", "small", "warning")
        step.problems[i]:SetWordWrap(false)
    end
    step.problem = Cards.Line(parent, 0, -(Setup.CONTENT_H - 18), LEFT_W, "body", "small", "warning")
    -- a failed apply that could not put everything back: what is left and one button that tries the way back again
    step.recoverText = Cards.Line(parent, 0, -(Setup.CONTENT_H - 60), LEFT_W - 200, "body", "small", "warning")
    step.recoverButton = Kit.Button(parent)
    step.recoverButton.frame:SetPoint("TOPRIGHT", parent, "TOPLEFT", LEFT_W, -(Setup.CONTENT_H - 64))
    -- the right side: the draft as it will look, and the lines of the choice
    step.caption = Cards.Line(parent, RIGHT_X, -(58 + SUM_STAGE_H + 6), RIGHT_W, "body", "small", "muted")
    step.caption:SetWordWrap(false)
    local colW = math.floor(RIGHT_W / LINE_COLUMNS)
    local perColumn = math.ceil(LINES / LINE_COLUMNS)
    for i = 1, LINES do
        local col, row = math.floor((i - 1) / perColumn), (i - 1) % perColumn
        step.lines[i] = Cards.Line(parent, RIGHT_X + col * colW, -(58 + SUM_STAGE_H + 30) - row * LINE_H, colW - 8,
            "body", "body", "text")
        step.lines[i]:SetWordWrap(false)
    end
    step.lineW = colW - 8
    -- the line of the changed modules shows the full list on the mouse when names were left out
    local hit = CreateFrame("Frame", nil, parent)
    hit:EnableMouse(true)
    hit:SetScript("OnEnter", function(self)
        if self.full and ns.Controls and ns.Controls.TipOn then
            ns.Controls.TipOn(self, self.full)
        end
    end)
    hit:SetScript("OnLeave", function()
        if ns.Controls and ns.Controls.TipOff then
            ns.Controls.TipOff()
        end
    end)
    hit:Hide()
    step.changedHit = hit
    function step:Refresh()
        local c = choice()
        local plan = Setup.Plan()
        self.plan = plan
        local rows = Setup.SummaryRows(c, plan)
        self.summary = rows
        for i = 1, #self.lines do
            self.lines[i]:SetText(rows[i] or "")
        end
        local hit = self.changedHit
        hit.full = nil
        hit:Hide()
        local changed = rows.changed
        if changed and self.lines[changed.index] then
            local fs = self.lines[changed.index]
            local _, cut = Setup.FitChanged(fs, changed.titles, self.lineW)
            if cut then
                hit.full = rows[changed.index]
                hit:ClearAllPoints()
                hit:SetAllPoints(fs)
                hit:Show()
            end
        end
        self.cards.current:SetText(string.format(L("Aktuelles Profil „%s“", "Current profile “%s”"), ns.DB.profileName),
            Setup.ProfileState(), Setup.ProfileHasChanges() and "" or L("empfohlen", "recommended"))
        self.cards.newProfile:SetText(string.format(L("Neues Profil „%s“", "New profile “%s”"),
            Presets.NewProfileName(c.style, c.visualDesign)),
            L("Dein bisheriges Profil bleibt unberührt.", "Your current profile stays untouched."),
            Setup.ProfileHasChanges() and L("empfohlen", "recommended") or "")
        self.cards.current:SetSelected(c.target ~= "newProfile")
        self.cards.newProfile:SetSelected(c.target == "newProfile")
        self.problem:SetText(Setup.PlanProblem(plan))
        local report = Setup.report
        local failed = report and report.ok == false and report.rolledBack == false and report.recovery ~= nil
        local recovered = report and report.ok == false and Setup.recovered == true
        if failed then
            self.recoverText:SetText(L("Nicht alles ließ sich zurücksetzen.", "Not everything could be put back.") .. " "
                .. (Setup.LeftoverText(report) or ""))
            Kit.SetColor(self.recoverText, "warning")
            self.recoverButton:Configure({ label = L("Erneut zurücksetzen", "Put back again"), run = function()
                Setup.Recover()
            end })
        elseif recovered then
            self.recoverText:SetText(L("Alles ist zurückgesetzt.", "Everything is put back."))
            Kit.SetColor(self.recoverText, "success")
        end
        self.recoverText:SetShown(failed or recovered or false)
        self.recoverButton.frame:SetShown(failed or false)
        local block = plan.ok and Setup.OverwriteRows(c, plan) or {}
        local fresh = c.target == "newProfile"
        self.overwrites = block
        local shownBlock = not fresh and #block > 0
        self.blockTitle:SetShown(shownBlock)
        self.blockEnd:SetShown(shownBlock)
        for i = 1, #self.rows do
            self.rows[i]:SetText(block[i] and block[i].text or "")
            self.rows[i]:SetShown(shownBlock and block[i] ~= nil)
        end
        -- the blocks follow each other: overwritten, created, the warnings
        local y = blockY
        if shownBlock then
            y = y - 22 - #block * ROW_H - 6
            self.blockEnd:ClearAllPoints()
            self.blockEnd:SetPoint("TOPLEFT", parent, "TOPLEFT", 12, y)
            y = y - 26
        end
        local create = plan.ok and Setup.CreateRows(c, plan) or {}
        self.created = create
        self.createTitle:ClearAllPoints()
        self.createTitle:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, y)
        self.createTitle:SetShown(#create > 0)
        for i = 1, #self.createRows do
            local line = self.createRows[i]
            line:ClearAllPoints()
            line:SetPoint("TOPLEFT", parent, "TOPLEFT", 12, y - 22 - (i - 1) * ROW_H)
            line:SetText(create[i] or "")
            line:SetShown(create[i] ~= nil)
        end
        if #create > 0 then
            y = y - 22 - math.min(#create, CREATE_ROWS) * ROW_H - 8
        end
        local dormant = plan.ok and plan.mapping and plan.mapping.dormant or {}
        local keepShown = #dormant > 0
        self.keepText = nil
        if keepShown then
            local list = Kit.ExceptionList(dormant)
            local text = c.keepExceptions and L("Gilt dann auch wieder: %s", "Then applies again too: %s")
                or L("Werden auf Standard gesetzt: %s", "Set to the default: %s")
            self.keepText = Kit.Short(string.format(text, list), 160)
            self.keep:Configure({ on = c.keepExceptions == true, onChange = function(value)
                Setup.Choose("keepExceptions", value or nil)
            end })
            self.keep.frame:ClearAllPoints()
            self.keep.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, y - 2)
            self.keepLabel:ClearAllPoints()
            self.keepLabel:SetPoint("TOPLEFT", parent, "TOPLEFT", 40, y)
            self.keepDesc:ClearAllPoints()
            self.keepDesc:SetPoint("TOPLEFT", parent, "TOPLEFT", 40, y - 18)
            self.keepDesc:SetText(self.keepText)
            y = y - 18 - math.max(16, self.keepDesc:GetStringHeight()) - 10
        end
        self.keep.frame:SetShown(keepShown)
        self.keepLabel:SetShown(keepShown)
        self.keepDesc:SetShown(keepShown)
        local problems = plan.ok and Setup.ProblemLines(plan, PROBLEM_ROWS - 1) or {}
        self.problemLines = problems
        self.problemTitle:ClearAllPoints()
        self.problemTitle:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, y)
        self.problemTitle:SetShown(#problems > 0)
        for i = 1, PROBLEM_ROWS do
            local line = self.problems[i]
            line:ClearAllPoints()
            line:SetPoint("TOPLEFT", parent, "TOPLEFT", 12, y - 22 - (i - 1) * 17)
            line:SetText(problems[i] or "")
            line:SetShown(problems[i] ~= nil)
        end
        self.stage = Setup.ShowStage(parent, RIGHT_X, -58, RIGHT_W, SUM_STAGE_H, true)
        self.preview = self.stage.blocks
        self.caption:SetText(plan.ok and Setup.PreviewCaption(c, plan) or "")
    end
    return step
end

Setup.RegisterStep({ id = "style", order = 10, build = styleStep,
    title = function() return L("Design", "Design") end })
-- the steps of the details (and the check) are shown after "Anpassen" only: "Fertig" on the first step takes the rest as it is
Setup.RegisterStep({ id = "arrange", order = 20, build = arrangeStep, visible = function() return Setup.detail == true end,
    title = function() return L("Anordnung", "Arrangement") end })
Setup.RegisterStep({ id = "summary", order = 90, build = summaryStep, visible = function() return Setup.detail == true end,
    title = function() return L("Prüfen und fertig", "Check and finish") end })
