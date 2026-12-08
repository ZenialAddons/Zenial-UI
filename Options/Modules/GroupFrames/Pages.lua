local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local GF = ns.GroupFrames

-- Settings pages of the group frames module: one parent page, one child page for the party and one for the raid.
-- Every default below modules.groupframes has exactly one control here (modules.groupframes.enabled is the module
-- switch on the modules page). Controls that change protected frames are marked: they take effect after combat.

local ROOT = "modules.groupframes."

Schema.Page({ id = "groupframes", order = 110, icon = "group", module = "groupframes",
    title = L("Gruppe und Raid", "Party and raid"), landing = "groupframes.party",
    tabs = { { "_root", L("Allgemein", "General") }, { "groupframes.party", L("Gruppe", "Party") },
        { "groupframes.raid", L("Raid", "Raid") }, { "groupframes.clicks", L("Klicks und Schnellzauber", "Clicks and quick spells") } },
    desc = L("Frames für Gruppe und Raid mit Rollen, Reichweite, Debuffs und eigenen Heilungseffekten.",
        "Frames for party and raid with roles, range, debuffs and your own healing effects.") })

Schema.Add("groupframes", {
    { type = "text", text = L("Änderungen an Größe und Anordnung wirken im Kampf erst danach.",
        "Changes to size and arrangement only take effect after combat.") },
    { type = "header", label = L("Klickbelegung", "Click casting") },
    { type = "toggle", path = ROOT .. "clickcast.enabled", protected = true,
        label = L("Klickbelegung verwenden", "Use click bindings"),
        desc = L("Ausgeschaltet gelten nur die Standardklicks.", "When off, only the default clicks apply.") },
    { type = "toggle", path = ROOT .. "clickcast.unitFrames", protected = true,
        label = L("Auch auf den Einheitenframes", "Also on the unit frames") },
    { type = "header", label = L("Leiterwerkzeuge", "Leader tools") },
    { type = "toggle", path = ROOT .. "leadertools.enabled", protected = true, layoutItem = "leadertools",
        label = L("Leiterwerkzeuge anzeigen", "Show the leader tools"),
        desc = L("Bereitschaftscheck, Rollenabfrage, Countdown und Marker als Leiste, sichtbar in Gruppe und Raid.",
            "Ready check, role poll, countdown and markers as a bar, visible in a party and a raid.") },
    { type = "select", path = ROOT .. "leadertools.visibility",
        label = ns.Visibility.Label(), values = ns.Visibility.Values({ "always", "mouseover" }) },
})

local GROWTH = {
    { "DOWN", L("Nach unten", "Down") }, { "UP", L("Nach oben", "Up") },
    { "RIGHT", L("Nach rechts", "Right") }, { "LEFT", L("Nach links", "Left") },
}

local function size(path, kindLabel, min, max)
    return { type = "slider", path = path, min = min, max = max, step = 1, unit = "px", protected = true,
        label = kindLabel[1], desc = kindLabel[2] }
end

-- The size slider of the raid: not a setting of its own but the six sizes (three brackets, width and height) together, as a
-- percentage of their defaults. It shows the setting of the profile (never an adjustment in force) and, when the six do not
-- follow one ratio, the ratio of the width of the middle bracket with a note.
local SIZE_STEP, SIZE_MIN, SIZE_MAX = 5, 50, 150
local SIZE_LIMITS = { width = { 40, 240 }, height = { 16, 120 } }

local function sizeValue(bracket, dim, percent)
    local value = math.floor(GF.defaults.raid.sizes[bracket][dim] * percent / 100 + 0.5)
    return math.max(SIZE_LIMITS[dim][1], math.min(SIZE_LIMITS[dim][2], value))
end

local function sizePath(bracket, dim)
    return ROOT .. "raid.sizes." .. bracket .. "." .. dim
end

-- the percentage the six sizes follow, or nil
local function commonSize()
    for percent = SIZE_MIN, SIZE_MAX, SIZE_STEP do
        local same = true
        for _, bracket in ipairs(GF.BRACKETS) do
            for _, dim in ipairs({ "width", "height" }) do
                same = same and ns.Controls.Value(sizePath(bracket, dim)) == sizeValue(bracket, dim, percent)
            end
        end
        if same then
            return percent
        end
    end
end

local function sizeRatio()
    local common = commonSize()
    if common then
        return common, true
    end
    local width = ns.Controls.Value(sizePath("medium", "width"))
    local percent = math.floor(width / GF.defaults.raid.sizes.medium.width * 100 / SIZE_STEP + 0.5) * SIZE_STEP
    return math.max(SIZE_MIN, math.min(SIZE_MAX, percent)), false
end

local function sizeRow()
    local text = L("Stellt alle drei Raidgrößen gemeinsam ein. Die einzelnen Maße stehen unter „Mehr Optionen“.",
        "Sets all three raid sizes together. The single values are under \"More options\".")
    local note = L("Einzelne Maße weichen ab.", "Single values differ.")
    return { type = "slider", min = SIZE_MIN, max = SIZE_MAX, step = SIZE_STEP, unit = "%", protected = true,
        label = L("Größe", "Size"),
        desc = function()
            local _, shared = sizeRatio()
            return shared and text or (text .. " " .. note)
        end,
        watch = ROOT .. "raid.sizes",
        get = function()
            return (sizeRatio())
        end,
        set = function(percent)
            for _, bracket in ipairs(GF.BRACKETS) do
                for _, dim in ipairs({ "width", "height" }) do
                    ns.DB.Set(sizePath(bracket, dim), sizeValue(bracket, dim, percent))
                end
            end
        end,
        isDefault = function()
            for _, bracket in ipairs(GF.BRACKETS) do
                for _, dim in ipairs({ "width", "height" }) do
                    if not ns.DB.IsDefault(sizePath(bracket, dim)) then
                        return false
                    end
                end
            end
            return true
        end,
        reset = function()
            for _, bracket in ipairs(GF.BRACKETS) do
                for _, dim in ipairs({ "width", "height" }) do
                    ns.DB.Reset(sizePath(bracket, dim))
                end
            end
        end }
end

-- Size and arrangement ------------------------------------------------------------------------------------------------

local function arrangement(kind)
    local base = ROOT .. kind .. "."
    local out = {
        { type = "header", label = L("Anzeige", "Display") },
        { type = "toggle", path = base .. "enabled", protected = true,
            label = L("Anzeigen", "Show"),
            desc = L("Blizzards Frames kehren erst nach einem Neustart zurück.",
                "Blizzard's frames only return after a restart.") },
        { type = "select", path = base .. "visibility",
            label = ns.Visibility.Label(), values = ns.Visibility.Values({ "always", "combat", "nocombat", "mouseover" }) },
        -- the click bindings live on the main page; one chip takes you there from every party and raid page
        { type = "links", items = { { label = L("Klickbelegung", "Click casting"), page = "groupframes",
            path = ROOT .. "clickcast.enabled" } } },
        { type = "header", label = L("Größe und Anordnung", "Size and arrangement") },
    }
    if kind == "party" then
        out[#out + 1] = size(base .. "width", { L("Breite", "Width") }, 60, 400)
        out[#out + 1] = size(base .. "height", { L("Höhe", "Height") }, 20, 120)
    else
        local TEXT = {
            small = {
                { L("Breite (klein)", "Width (small)"), L("Gilt bei bis zu 10 Spielern.",
                    "Applies with up to 10 players.") },
                { L("Höhe (klein)", "Height (small)"), L("Gilt bei bis zu 10 Spielern.",
                    "Applies with up to 10 players.") },
            },
            medium = {
                { L("Breite (mittel)", "Width (medium)"), L("Gilt bei bis zu 25 Spielern.",
                    "Applies with up to 25 players.") },
                { L("Höhe (mittel)", "Height (medium)"), L("Gilt bei bis zu 25 Spielern.",
                    "Applies with up to 25 players.") },
            },
            large = {
                { L("Breite (groß)", "Width (large)"), L("Gilt bei bis zu 40 Spielern.",
                    "Applies with up to 40 players.") },
                { L("Höhe (groß)", "Height (large)"), L("Gilt bei bis zu 40 Spielern.",
                    "Applies with up to 40 players.") },
            },
        }
        -- the size slider is the main option; the six single sizes sit behind "More options"
        out[#out + 1] = sizeRow()
        for _, bracket in ipairs(GF.BRACKETS) do
            out[#out + 1] = size(base .. "sizes." .. bracket .. ".width", TEXT[bracket][1], 40, 240)
            out[#out + 1] = size(base .. "sizes." .. bracket .. ".height", TEXT[bracket][2], 16, 120)
            out[#out - 1].more, out[#out].more = true, true
        end
    end
    out[#out + 1] = { type = "slider", more = true, path = base .. "spacing", min = 0, max = 20, step = 1, unit = "px",
        protected = true,
        label = L("Abstand", "Spacing") }
    out[#out + 1] = { type = "select", path = base .. "orientation", protected = true,
        label = L("Ausrichtung", "Orientation"),
        values = { { "vertical", L("Senkrecht", "Vertical") }, { "horizontal", L("Waagerecht", "Horizontal") } } }
    out[#out + 1] = { type = "select", path = base .. "growth", protected = true, values = GROWTH,
        label = L("Wachstumsrichtung", "Growth direction"),
        desc = L("Bei senkrechter Ausrichtung gelten oben und unten, bei waagerechter links und rechts.",
            "Vertical orientation uses up and down, horizontal uses left and right.") }
    if kind == "raid" then
        out[#out + 1] = { type = "select", path = base .. "groupGrowth", protected = true, values = GROWTH,
            label = L("Richtung der Gruppen", "Group direction"),
            desc = L("Sie liegt quer zur Wachstumsrichtung der Mitglieder.",
                "It runs across the growth direction of the members.") }
        out[#out + 1] = { type = "select", path = base .. "sort", protected = true,
            label = L("Sortierung", "Sorting"),
            values = { { "group", L("Raidgruppe", "Raid group") }, { "role", L("Rolle", "Role") },
                { "class", L("Klasse", "Class") } } }
        out[#out + 1] = { type = "select", more = true, path = base .. "layoutMode", protected = true,
            label = L("Anordnung der Raidgruppen", "Raid group arrangement"),
            desc = L("Wählbar nur bei Sortierung nach Raidgruppe.", "Only available when sorted by raid group."),
            values = { { "groups", L("Je Gruppe", "By group") }, { "flow", L("Fließend", "Flowing") } },
            disabled = function()
                return ns.Controls.Value(base .. "sort") ~= "group"
            end }
        out[#out + 1] = { type = "toggle", more = true, path = base .. "hideEmptyGroups", protected = true,
            label = L("Leere Gruppen ausblenden", "Hide empty groups"),
            desc = L("Die übrigen Gruppen rücken zusammen.", "The other groups close up."),
            disabled = function()
                return ns.Controls.Value(base .. "sort") ~= "group" or ns.Controls.Value(base .. "layoutMode") ~= "groups"
            end }
    else
        out[#out + 1] = { type = "toggle", more = true, path = base .. "showPlayer", protected = true,
            label = L("Mich selbst anzeigen", "Show myself") }
        out[#out + 1] = { type = "toggle", more = true, path = base .. "showSolo", protected = true,
            label = L("Auch allein anzeigen", "Also show when solo") }
        out[#out + 1] = { type = "toggle", more = true, path = base .. "useRaidStyle", protected = true,
            label = L("Raid-Darstellung nutzen", "Use the raid style"),
            desc = L("Gruppen mit fünf Spielern nutzen Größen und Sortierung des Raids.",
                "Groups of five players use the sizes and sorting of the raid.") }
        out[#out + 1] = { type = "toggle", more = true, path = base .. "memberTarget.enabled", protected = true,
            label = L("Ziele der Mitglieder", "Member targets"),
            desc = L("Zeigt neben jedem Mitglied dessen Ziel.", "Shows each member's target next to them.") }
        local width = size(base .. "memberTarget.width", { L("Breite der Ziele", "Target width") }, GF.MEMBER_TARGET_MIN,
            GF.MEMBER_TARGET_MAX)
        width.more = true
        width.disabled = function()
            return ns.Controls.Value(base .. "memberTarget.enabled") ~= true
        end
        out[#out + 1] = width
        out[#out + 1] = { type = "toggle", more = true, path = base .. "memberCast.enabled", protected = true,
            label = L("Zauber der Mitglieder", "Member casts"),
            desc = L("Zeigt unter jedem Mitglied, was es gerade wirkt.", "Shows below each member what they are casting.") }
        local height = size(base .. "memberCast.height", { L("Höhe der Castbar", "Cast bar height") }, GF.MEMBER_CAST_MIN,
            GF.MEMBER_CAST_MAX)
        height.more = true
        height.disabled = function()
            return ns.Controls.Value(base .. "memberCast.enabled") ~= true
        end
        out[#out + 1] = height
    end
    return out
end

-- Quick spells ------------------------------------------------------------------------------------------------------------------
-- The row of spell buttons beside every member (Geometry.lua, Actions.lua). The spells themselves are chosen on the page of the
-- click bindings. Three defaults have no control on purpose: contextSlots (the one switch below reserves 0 or the default 2 of
-- the places for resurrect and dispel), missing (missingSlots 0 is off) and hideDuplicateMissingIcons (the symbol always gives
-- way to the button that is shown). dispel and revive are written by the one switch "Resurrect and dispel".

local function quickSpells(kind)
    local base = ROOT .. kind .. ".actions."
    local lim = GF.ACTIONS_LIMITS
    -- a party in the raid style shows the raid row: its own values do nothing then
    local function raidStyle()
        return kind == "party" and ns.Controls.Value(ROOT .. "party.useRaidStyle") == true
    end
    local function off()
        return raidStyle() or ns.Controls.Value(base .. "enabled") ~= true
    end
    local function slots(name, label, range)
        return { type = "slider", path = base .. name, min = range[1], max = range[2], step = 1, protected = true, label = label,
            disabled = off }
    end
    local out = { { type = "header", label = L("Schnellzauber", "Quick spells") } }
    if kind == "party" then
        out[#out + 1] = { type = "text", hidden = function() return not raidStyle() end,
            text = L("Mit Raid-Darstellung gelten die Einstellungen vom Raid.", "With the raid style the settings of the raid apply.") }
    end
    out[#out + 1] = { type = "toggle", path = base .. "enabled", protected = true, disabled = raidStyle,
        label = L("Schnellzauber anzeigen", "Show quick spells"),
        desc = L("Die Zauber wählst du unter „Klicks und Schnellzauber“.", "You choose the spells under \"Clicks and quick spells\".") }
    out[#out + 1] = { type = "slider", path = base .. "size", min = lim.size[1], max = lim.size[2], step = 1, unit = "px",
        protected = true, label = L("Größe der Zauber", "Spell size"), disabled = off }
    out[#out + 1] = slots("fixedSlots", L("Feste Zauber", "Fixed spells"), lim.fixed)
    out[#out + 1] = { type = "toggle", protected = true, disabled = off, label = L("Wiederbeleben und Entbannen", "Resurrect and dispel"),
        watch = { base .. "dispel", base .. "revive" },
        get = function()
            return ns.Controls.Value(base .. "dispel") == true or ns.Controls.Value(base .. "revive") == true
        end,
        set = function(on)
            ns.DB.Set(base .. "dispel", on == true)
            ns.DB.Set(base .. "revive", on == true)
        end,
        isDefault = function()
            return ns.DB.IsDefault(base .. "dispel") and ns.DB.IsDefault(base .. "revive")
        end,
        reset = function()
            ns.DB.Reset(base .. "dispel")
            ns.DB.Reset(base .. "revive")
        end }
    out[#out + 1] = slots("missingSlots", L("Fehlende Buffs", "Missing buffs"), lim.missing)
    out[#out + 1] = { type = "select", more = true, path = base .. "side", protected = true, disabled = off,
        label = L("Seite der Zauber", "Spell side"),
        values = { { "auto", L("Automatisch", "Automatic") }, { "left", L("Links", "Left") }, { "right", L("Rechts", "Right") },
            { "top", L("Oben", "Top") }, { "bottom", L("Unten", "Bottom") } } }
    out[#out + 1] = { type = "slider", more = true, path = base .. "gap", min = lim.gap[1], max = lim.gap[2], step = 1, unit = "px",
        protected = true, label = L("Abstand der Zauber", "Spell gap"), disabled = off }
    return out
end

-- Places of the icons -------------------------------------------------------------------------------------------------------

local CORNERS = {
    { "topleft", L("Oben links", "Top left") }, { "topright", L("Oben rechts", "Top right") },
    { "bottomleft", L("Unten links", "Bottom left") }, { "bottomright", L("Unten rechts", "Bottom right") },
}
local MARKER_PLACES = { { "top", L("Oben", "Top") }, CORNERS[1], CORNERS[2], CORNERS[3], CORNERS[4] }
local SHARED_CORNER = L("Symbole in derselben Ecke stehen nebeneinander.", "Icons in the same corner sit side by side.")

-- A row for the place of a symbol: only while its switch is on.
local function place(path, switch, values, label, desc)
    return { type = "select", more = true, path = path, protected = true, values = values, label = label, desc = desc,
        disabled = function()
            return ns.Controls.Value(switch) ~= true
        end }
end

-- Display --------------------------------------------------------------------------------------------------------------

local function display(kind)
    local base = ROOT .. kind .. "."
    return {
        { type = "header", label = L("Leben und Text", "Health and text") },
        { type = "select", path = base .. "healthColor",
            label = L("Farbe der Lebensleiste", "Health bar colour"),
            values = { { "class", L("Klassenfarbe", "Class colour") }, { "single", L("Eine Farbe", "Single colour") } } },
        { type = "color", more = true, path = base .. "healthSingle", alpha = false,
            label = L("Einzelne Farbe", "Single colour"),
            disabled = function()
                return ns.Controls.Value(base .. "healthColor") ~= "single"
            end },
        { type = "select", path = base .. "text",
            label = L("Text", "Text"),
            desc = L("Die zweite Zeile unter dem Namen braucht eine Höhe ab etwa 34.",
                "The second line under the name needs a height of about 34 or more."),
            values = {
                { "name", L("Name", "Name") },
                { "name-deficit", L("Name und Fehlbetrag", "Name and missing health") },
                { "name-percent", L("Name und Prozent", "Name and percent") },
                { "deficit", L("Fehlbetrag", "Missing health") },
                { "percent", L("Prozent", "Percent") },
                { "none", L("Kein Text", "No text") },
            } },
        { type = "toggle", path = base .. "healPrediction",
            label = L("Eingehende Heilung", "Incoming heals") },
        { type = "toggle", more = true, path = base .. "lowHealth",
            label = L("Warnung bei wenig Leben", "Low health warning"),
            desc = L("Färbt die Leiste rot, wenn das Leben unter 35 Prozent fällt.",
                "Tints the bar red when health falls below 35 percent.") },
        { type = "header", label = L("Ressource", "Resource") },
        { type = "select", more = true, path = base .. "power.mode",
            label = L("Ressourcenleiste", "Resource bar"),
            values = { { "all", L("Für alle", "For everyone") }, { "healers", L("Nur Heiler", "Healers only") },
                { "none", L("Keine", "None") } } },
        { type = "slider", more = true, path = base .. "power.height", min = 1, max = 12, step = 1, unit = "px",
            label = L("Höhe der Ressourcenleiste", "Resource bar height") },
        { type = "header", label = L("Reichweite", "Range") },
        { type = "toggle", more = true, path = base .. "range.enabled",
            label = L("Außer Reichweite ausblenden", "Fade out of range") },
        { type = "slider", more = true, path = base .. "range.alpha", min = 0, max = 1, step = 0.05, format = "%.2f",
            label = L("Deckkraft außer Reichweite", "Opacity out of range") },
        { type = "header", label = L("Symbole und Hervorhebungen", "Icons and highlights") },
        { type = "toggle", more = true, path = base .. "role",
            label = L("Rollensymbol", "Role icon") },
        place(base .. "rolePosition", base .. "role", CORNERS, L("Platz des Rollensymbols", "Role icon position"),
            SHARED_CORNER),
        { type = "toggle", more = true, path = base .. "leader",
            label = L("Anführer und Assistenten", "Leader and assistants") },
        { type = "toggle", more = true, path = base .. "raidTarget",
            label = L("Zielmarkierung", "Raid marker") },
        place(base .. "raidTargetPosition", base .. "raidTarget", MARKER_PLACES,
            L("Platz der Zielmarkierung", "Raid marker position")),
        { type = "toggle", more = true, path = base .. "threat",
            label = L("Bedrohungsrahmen", "Threat outline") },
        { type = "toggle", more = true, path = base .. "targetHighlight",
            label = L("Ziel hervorheben", "Highlight the target") },
        { type = "toggle", more = true, path = base .. "readyCheck",
            label = L("Bereitschaftscheck", "Ready check") },
        { type = "toggle", more = true, path = base .. "resurrect",
            label = L("Eingehende Wiederbelebung", "Incoming resurrection") },
        { type = "toggle", more = true, path = base .. "summon",
            label = L("Ausstehende Beschwörung", "Pending summon") },
    }
end

-- Auras ------------------------------------------------------------------------------------------------------------------

local function auras(kind)
    local base = ROOT .. kind .. "."
    return {
        { type = "header", label = L("Auren", "Auras") },
        { type = "toggle", path = base .. "dispel.enabled",
            label = L("Bannbarer Debuff", "Dispellable debuff"),
            desc = L("Der Rahmen hat die Farbe der Bannart.", "The border has the colour of the dispel type.") },
        { type = "slider", more = true, path = base .. "dispel.size", min = 8, max = 40, step = 1, unit = "px",
            label = L("Größe des bannbaren Debuffs", "Size of the dispellable debuff") },
        { type = "toggle", path = base .. "debuffs.enabled",
            label = L("Debuffs", "Debuffs"),
            desc = L("Zeigt nur Debuffs, die für den Raid wichtig sind.",
                "Shows only debuffs that matter for the raid.") },
        place(base .. "debuffs.position", base .. "debuffs.enabled", CORNERS,
            L("Platz der Debuffs", "Debuff position"),
            L("Die Reihe wächst von der Ecke zur Mitte.", "The row grows from the corner towards the middle.")),
        { type = "slider", path = base .. "debuffs.max", min = 1, max = 6, step = 1,
            label = L("Anzahl der Debuffs", "Number of debuffs"),
            desc = L("Die Leistungsstufe kann die Höchstzahl weiter begrenzen.",
                "The performance level can limit the maximum further.") },
        { type = "slider", path = base .. "debuffs.size", min = 8, max = 32, step = 1, unit = "px",
            label = L("Größe der Debuffs", "Size of the debuffs") },
        { type = "toggle", more = true, path = base .. "ownBuffs.enabled",
            label = L("Eigene Heilungseffekte", "Own healing effects"),
            desc = L("Zeigt deine Buffs wie Heilung über Zeit oben rechts.",
                "Shows your buffs such as healing over time at the top right.") },
        { type = "slider", more = true, path = base .. "ownBuffs.max", min = 1, max = 6, step = 1,
            label = L("Anzahl der eigenen Effekte", "Number of own effects"),
            desc = L("Die Leistungsstufe kann die Höchstzahl weiter begrenzen.",
                "The performance level can limit the maximum further.") },
        { type = "slider", more = true, path = base .. "ownBuffs.size", min = 8, max = 32, step = 1, unit = "px",
            label = L("Größe der eigenen Effekte", "Size of the own effects") },
        { type = "toggle", more = true, path = base .. "missingBuffs",
            label = L("Fehlende Buffs anzeigen", "Show missing buffs"),
            desc = L("Zeigt unten rechts, welchen deiner Buffs ein Mitglied außerhalb des Kampfes nicht hat.",
                "Shows at the bottom right which of your buffs a member lacks out of combat.") },
    }
end

-- No choice row at the top of these two pages (each is a tab of its own): the copy to the other kind stands at the end.
local function extras(kind)
    local id = "groupframes." .. kind
    return {
        { type = "header", label = L("Extras", "Extras") },
        { type = "action", more = true, button = L("Übertragen", "Copy"), label = L("Auf andere übertragen", "Copy to others"),
            disabled = function()
                return ns.C.inCombat()
            end,
            run = function()
                ns.Config.OpenCopy(id)
            end },
    }
end

local PAGES = {
    { "party", 10, L("Gruppe", "Party") },
    { "raid", 20, L("Raid", "Raid") },
}

for _, def in ipairs(PAGES) do
    local id = "groupframes." .. def[1]
    Schema.Page({ id = id, parent = "groupframes", order = def[2], icon = "group", module = "groupframes",
        title = def[3], desc = def[4], copyGroup = "kinds", copyBase = "modules.groupframes." .. def[1] .. "." })
    local controls = {}
    for _, part in ipairs({ arrangement(def[1]), quickSpells(def[1]), display(def[1]), auras(def[1]), extras(def[1]) }) do
        for i = 1, #part do
            controls[#controls + 1] = part[i]
        end
    end
    Schema.Add(id, controls)
end

-- The choice also stands in the layout editor's side bar.
for _, kind in ipairs(GF.KINDS) do
    ns.Visibility.RegisterPanel(kind, ROOT .. kind .. ".visibility", { "always", "combat", "nocombat", "mouseover" }, "groupframes." .. kind)
end
ns.Visibility.RegisterPanel("leadertools", ROOT .. "leadertools.visibility", { "always", "mouseover" }, "groupframes")
