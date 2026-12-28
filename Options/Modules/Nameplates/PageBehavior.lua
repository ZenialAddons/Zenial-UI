local ADDON, ns = ...

local C, D, L, NP, Schema = ns.C, ns.D, ns.L, ns.NP, ns.Schema

-- The settings page "Verhalten" below the nameplates page: what applies to every design, whatever the design shows. The
-- settings keep their profile paths and defaults.
Schema.Page({ id = "nameplates.behavior", parent = "nameplates", order = 30, icon = "nameplate", module = "nameplates",
    title = L("Verhalten", "Behaviour"),
    desc = L("Gilt für jedes Design.", "Applies to every design.") })

local P = "modules.nameplates."

Schema.Add("nameplates.behavior", {
    { type = "header", label = L("Größe und Stapeln", "Size and stacking") },
    { type = "slider", path = P .. "scale", min = 0.5, max = 2, step = 0.05, format = "%.2f",
        label = L("Skalierung", "Scale") },
    { type = "select", path = P .. "stacking",
        hidden = function() return not ns.NP.StackingAvailable() end,
        label = L("Plaketten stapeln statt überlappen", "Stack plates instead of overlapping"),
        desc = L("Ändert eine Einstellung des Spiels.", "Changes a setting of the game."),
        values = { { "game", L("Wie im Spiel eingestellt", "As set in the game") },
            { "stack", L("Stapeln", "Stack") }, { "overlap", L("Überlappen", "Overlap") } } },

    { type = "header", label = L("Ziel", "Target") },
    { type = "slider", path = P .. "target.scale", min = 1, max = 1.5, step = 0.05, format = "%.2f",
        label = L("Ziel vergrößern", "Enlarge target"),
        desc = L("Bei 1 bleibt alles unverändert.", "At 1 nothing changes.") },
    { type = "slider", path = P .. "nonTargetAlpha", min = 0.1, max = 1, step = 0.05, percent = true,
        label = L("Andere Plaketten abdunkeln", "Dim other plates"),
        desc = L("Deckkraft der Plaketten, die nicht dein Ziel sind. Bei 1 bleibt alles unverändert.",
            "Opacity of the plates that are not your target. At 1 nothing changes.") },

    { type = "header", label = L("Farben", "Colours") },
    -- one choice over two stored values: classColors (on or off, as ever) and classColorScope (for whom)
    { type = "select", path = P .. "classColorScope",
        label = L("Klassenfarben bei Spielern", "Class colours for players"),
        values = { { "all", L("Alle", "All") }, { "hostile", L("Nur Gegner", "Enemies only") }, { "off", L("Aus", "Off") } },
        get = function()
            if ns.DB.Get(P .. "classColors") ~= true then
                return "off"
            end
            return ns.DB.Get(P .. "classColorScope") == "hostile" and "hostile" or "all"
        end,
        set = function(value)
            if value == "off" then
                ns.DB.Set(P .. "classColors", false)
                return
            end
            ns.DB.Set(P .. "classColorScope", value == "hostile" and "hostile" or "all")
            ns.DB.Set(P .. "classColors", true)
        end,
        reset = function()
            ns.DB.Reset(P .. "classColorScope")
            ns.DB.Reset(P .. "classColors")
        end,
        isDefault = function()
            return ns.DB.IsDefault(P .. "classColorScope") and ns.DB.IsDefault(P .. "classColors")
        end },
    { type = "select", path = P .. "playerNames",
        label = L("Namen von Spielern färben", "Colour the names of players"),
        desc = L("Gilt, solange das Design keine eigene Namensfarbe hat.", "Applies while the design has no name colour of its own."),
        values = { { "off", L("Aus", "Off") }, { "hostile", L("Gegner rot", "Enemies red") },
            { "both", L("Gegner rot, Freunde grün", "Enemies red, friends green") } } },
    { type = "toggle", path = P .. "playerBorder",
        label = L("Roter Rahmen bei gegnerischen Spielern", "Red outline on enemy players") },
    { type = "toggle", path = P .. "threat.enabled",
        label = L("Bedrohungsfarben", "Threat colours") },
    { type = "select", path = P .. "threat.role",
        label = L("Rolle für die Farben", "Role for the colours"),
        desc = L("Automatisch nutzt die Rolle deines Charakters.", "Automatic uses your character's role."),
        values = { { "auto", L("Automatisch", "Automatic") }, { "TANK", L("Tank", "Tank") },
            { "DAMAGER", L("Schaden oder Heilung", "Damage or healing") } } },

    { type = "header", label = L("Freundliche Einheiten", "Friendly units") },
    { type = "select", path = P .. "friendly.style",
        label = L("Darstellung", "Style"),
        desc = L("Bei „Aus“ bleibt die Darstellung des Spiels.", "With \"Off\" the game's own look stays."),
        values = { { "name", L("Nur Name", "Name only") }, { "bar", L("Lebensbalken", "Health bar") },
            { "off", L("Aus", "Off") } } },
    { type = "text", text = L("Braucht die Spieloption für Namensplaketten freundlicher Einheiten.",
        "Needs the game option for friendly nameplates.") },
    { type = "action", button = L("Einschalten", "Turn on"),
        hidden = function() return not ns.NP.FriendlyOptionAvailable() end,
        label = L("Spieloption für freundliche Spieler", "Game option for friendly players"),
        desc = L("Ändert eine Einstellung des Spiels.", "Changes a setting of the game."),
        disabled = function() return ns.NP.FriendlyOptionOn() or ns.C.inCombat() end,
        run = function() ns.NP.EnableFriendlyOption() end },
    { type = "select", path = P .. "friendly.instance",
        hidden = function() return not ns.NP.InstanceAvailable() end,
        label = L("Mitspieler in Dungeons und Raids", "Players in dungeons and raids"),
        desc = L("Dort sind nur die Plaketten des Spiels möglich.", "Only the game's own plates are possible there."),
        values = { { "game", L("Wie im Spiel eingestellt", "As set in the game") },
            { "name", L("Nur Name", "Name only") }, { "bar", L("Lebensbalken", "Health bar") } } },
})

-- The preview strip of this page: a small scene of example plates (NP.NewPreviewPlate, NP.Style, NP.FillPreview; the example plate
-- of the designer), drawn with the settings of the page: scale, the larger target, the dimmed others, the threat colours of the
-- role, the class colour of a player and two plates that overlap or stand stacked (only where the game has the setting). Nothing
-- of the real plates is read or touched. Not shown: friendly units (the example plate is a hostile bar plate) and the game option for
-- friendly players, they depend on the game's state.
-- Readable in every room: the plate behind of two overlapping ones is drawn without its texts, auras and marker (the one in front
-- keeps them, so no text lies on another), and a strip or example box narrower than NARROW (a small window, the example of the
-- switched-off module) leaves out the plate without threat (the second one) instead of drawing all of them smaller. It goes by
-- the room only, so a setting such as the scale never takes a plate away. The scene is not dimmed: the strip shows only
-- while the module is on, and the page of a switched-off module shows it as its example.
local MARGIN, GAP, PAIR_GAP, HEIGHT = 12, 14, 28, 150
local OVERLAP = 0.5
local NARROW = 640
local SAMPLE_CLASS = "MAGE"
local STACK_KEY = "plates.stackingPreview"

-- the plates of the scene; threat: the state the plate shows, class: a player (coloured by class while that setting is on)
local SCENE = {
    { state = "target", threat = "aggro" },
    { threat = "loose" },
    { class = SAMPLE_CLASS },
}
local PAIR = { {}, {} }

local function tankRole(db)
    local role = type(db.threat) == "table" and db.threat.role
    if role == "TANK" then
        return true
    elseif role == "DAMAGER" then
        return false
    end
    return ns.Situation and ns.Situation.role == "TANK"
end

-- The colour of the bar as the plate on the screen paints it: threat (hostile units in combat), then class of players.
local function paintBar(P, db, def)
    local threatOn = type(db.threat) == "table" and db.threat.enabled == true
    local r, g, b
    if threatOn and def.threat then
        local tank = tankRole(db)
        local aggro = def.threat == "aggro"
        r, g, b = D.color((aggro == tank) and "success" or "danger")
    elseif db.classColors == true and def.class then
        r, g, b = D.barClassColor(def.class)
    end
    if r then
        D.barColor(P.bar, r, g, b)
    end
end

local function stackingOn(db)
    if db.stacking == "stack" then
        return true
    elseif db.stacking == "overlap" then
        return false
    end
    local bit = type(Enum) == "table" and type(Enum.NamePlateStackType) == "table" and Enum.NamePlateStackType.Enemy or 1
    return C.guard(STACK_KEY, GetCVarBitfield, "nameplateStackingTypes", bit) == true
end

local function plateFor(stage, i)
    local P = stage.plates[i]
    if not P then
        P = NP.NewPreviewPlate(stage.canvas)
        stage.plates[i] = P
    end
    return P
end

-- The texts, auras and marker of a plate that stands behind another one (the bar and its frame stay).
local function strip(P)
    if P.nameText then
        P.nameText:SetText("")
    end
    if P.healthText then
        P.healthText:SetText("")
    end
    if P.levelText then
        P.levelText:SetText("")
    end
    if P.raidIcon then
        P.raidIcon:Hide()
    end
    if P.auras and P.aurasOn then
        P.auras:SetItems(nil, nil)
    end
end

-- Styles and fills one plate; returns its cell (width, height, scale) in the units of the canvas. `behind`: the plate stands behind
-- another one (drawn without the data of the newer kinds and without its texts).
local function drawPlate(stage, i, db, def, behind)
    local P = plateFor(stage, i)
    P.previewDesign = nil
    NP.Style(P)
    local sample = NP.PreviewSample(def.state, behind == true)
    if def.threat then
        sample.threat = def.threat
    end
    sample.player = def.class ~= nil or nil -- (the plate in a class colour is a hostile player: its name and outline)
    NP.FillPreview(P, sample)
    paintBar(P, db, def)
    if behind then
        strip(P)
    end
    local w, h = NP.BaseSize(P)
    local s = P.pscale or 1
    local l, r, t, b = P.extL or 0, P.extR or 0, P.extT or 0, P.extB or 0
    return P, { w = (l + w + r) * s, h = (b + h + t) * s, bar = h * s, left = l * s, bottom = b * s, barW = w * s, s = s }
end

local function place(stage, P, cell, x, y)
    P:ClearAllPoints()
    -- offsets count in the scale of the plate
    P:SetPoint("CENTER", stage.canvas, "BOTTOMLEFT", (x + cell.left + cell.barW / 2) / cell.s,
        (y + cell.bottom + cell.bar / 2) / cell.s)
    P:Show()
end

Schema.Preview("nameplates.behavior", {
    height = HEIGHT,
    build = function(stage)
        stage.plates = {}
    end,
    update = function(stage)
        local db = NP.M and NP.M.db
        for i = 1, #stage.plates do
            stage.plates[i]:Hide()
        end
        if not db or (C.inCombat() and #stage.plates == 0) then
            stage.canvas:Hide()
            return
        end
        stage.canvas:Show()
        local pair = NP.StackingAvailable()
        local cells, count = {}, 0
        for _, def in ipairs(SCENE) do
            count = count + 1
            local P, cell = drawPlate(stage, count, db, def)
            cells[count] = { P = P, cell = cell }
        end
        local pairCells = {}
        local pairW, pairH, step = 0, 0, 0
        if pair then
            local stacked = stackingOn(db)
            for k, def in ipairs(PAIR) do
                count = count + 1
                local P, cell = drawPlate(stage, count, db, def, not stacked and k == 1)
                pairCells[#pairCells + 1] = { P = P, cell = cell }
                pairW = math.max(pairW, cell.w)
            end
            local first = pairCells[1].cell
            step = stacked and first.h or first.bar * OVERLAP
            pairH = first.h + step
        end
        local function measure(list)
            local w, h = 0, 0
            for i = 1, #list do
                w = w + list[i].cell.w + (i > 1 and GAP or 0)
                h = math.max(h, list[i].cell.h)
            end
            return w + (pair and (PAIR_GAP + pairW) or 0) + 2 * MARGIN, math.max(h, pairH) + 2 * MARGIN
        end
        local row = cells
        local width, height = measure(row)
        if stage.width < NARROW and #cells > 2 then
            -- too narrow for every plate: the one without threat goes, the others stay readable
            cells[2].P:Hide()
            row = { cells[1], cells[3] }
            width, height = measure(row)
        end
        stage:Fit(width, height)
        local x = MARGIN
        for i = 1, #row do
            local c = row[i]
            place(stage, c.P, c.cell, x, (height - c.cell.h) / 2)
            x = x + c.cell.w + GAP
        end
        if pair then
            x = x - GAP + PAIR_GAP
            local top = (height + pairH) / 2
            for i = 1, #pairCells do
                local c = pairCells[i]
                place(stage, c.P, c.cell, x + (pairW - c.cell.w) / 2, top - c.cell.h - (i - 1) * step)
            end
        end
    end,
})
