local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local DT = ns.DT

-- Settings page of the damage text module. Every default under modules.damagetext has exactly one control. A control that
-- stands for client settings is hidden when the client has none of them; the font choices are hidden on a client whose language
-- none of the fonts covers (Korean, Chinese).
Schema.Page({ id = "damagetext", order = 240, icon = "damage", module = "damagetext",
    title = L("Damage Text", "Damage Text"),
    tabs = { { "_root", L("Zahlen", "Numbers") }, { "texts", L("Krit- und Kill-Texte", "Crit and kill texts") } },
    desc = L("Schrift, Größe und Farben der Kampfzahlen.", "Font, size and colours of the combat numbers.") })

local function critLoaded()
    local _, loaded = C_AddOns.IsAddOnLoaded("ZenialCrit")
    return loaded == true
end

local function noFonts()
    return DT.Script() == "cjk"
end

local function missing(setting)
    return function()
        return not DT.CVars.Available(setting)
    end
end

local function off(path)
    return function()
        return ns.Controls.Value(path) ~= true
    end
end

local EVENTS = {
    { "evDodge", L("Ausweichen, Parieren, Verfehlen", "Dodge, parry, miss") },
    { "evReduction", L("Blocken, Absorbieren, Widerstehen", "Block, absorb, resist") },
    { "evAuras", L("Auren", "Auras") },
    { "evCombat", L("Kampf beginnt und endet", "Combat starts and ends") },
    { "evReactives", L("Reaktive Fähigkeiten", "Reactive abilities") },
    { "evEnergy", L("Ressourcengewinn", "Resource gains") },
    { "evLowHealth", L("Wenig Leben oder Mana", "Low health or mana") },
}

local controls = {
    { type = "header", label = L("Zahlen über Gegnern", "Numbers over enemies") },
    { type = "select", path = "modules.damagetext.worldFont", values = DT.FontValues, hidden = noFonts,
        label = L("Schrift", "Font"),
        desc = L("Wirkt ab dem nächsten Einloggen.", "Takes effect at your next login.") },
    { type = "text", hidden = function() return not critLoaded() end,
        text = function()
            return L("ZENIAL Crit legt diese Schrift ebenfalls fest. Eine Auswahl hier hat Vorrang.",
                "ZENIAL Crit sets this font as well. A choice here takes precedence.")
        end },
    { type = "slider", path = "modules.damagetext.worldScale", min = 0.5, max = 2.5, step = 0.05,
        hidden = missing("worldScale"), label = L("Größe", "Size") },
    { type = "toggle", path = "modules.damagetext.showDamage", hidden = missing("showDamage"),
        label = L("Ausgehender Schaden", "Outgoing damage") },
    { type = "toggle", path = "modules.damagetext.showHealing", hidden = missing("showHealing"),
        label = L("Heilung", "Healing") },
    { type = "toggle", more = true, path = "modules.damagetext.showPeriodic", hidden = missing("showPeriodic"),
        label = L("Schaden über Zeit", "Damage over time") },
    { type = "toggle", more = true, path = "modules.damagetext.showPet", hidden = missing("showPet"),
        label = L("Begleiter", "Pets") },
    { type = "slider", more = true, path = "modules.damagetext.worldGravity", min = -5, max = 5, step = 0.25,
        hidden = missing("worldGravity"), label = L("Schwerkraft", "Gravity"),
        desc = L("Negative Werte lassen die Zahlen steigen.", "Negative values make the numbers rise.") },
    { type = "slider", more = true, path = "modules.damagetext.worldDuration", min = 0.3, max = 3, step = 0.1,
        hidden = missing("worldDuration"), label = L("Anzeigedauer", "Display time") },

    { type = "header", label = L("Kampftext am Spieler", "Combat text on you") },
    { type = "toggle", path = "modules.damagetext.selfShow", hidden = missing("selfShow"),
        label = L("Anzeigen", "Show") },
    { type = "select", path = "modules.damagetext.selfFont", values = DT.FontValues, hidden = noFonts,
        label = L("Schrift", "Font") },
    { type = "slider", path = "modules.damagetext.selfSize", min = 12, max = 48, step = 1,
        label = L("Größe", "Size") },
    { type = "slider", path = "modules.damagetext.critSize", min = 20, max = 80, step = 1,
        label = L("Größe bei Krit", "Crit size") },
    { type = "slider", more = true, path = "modules.damagetext.critPop", min = 1, max = 3, step = 0.1,
        label = L("Aufpoppen", "Pop"),
        desc = L("Wie viel größer ein Krit zuerst erscheint.", "How much larger a crit first appears.") },
    { type = "toggle", path = "modules.damagetext.critColorOn", label = L("Eigene Farbe bei Krit", "Own crit colour") },
    { type = "color", path = "modules.damagetext.critColor", alpha = false, disabled = off("modules.damagetext.critColorOn"),
        label = L("Farbe bei Krit", "Crit colour") },
    { type = "toggle", more = true, path = "modules.damagetext.colorsOn", label = L("Eigene Farben", "Own colours") },
    { type = "color", more = true, path = "modules.damagetext.colorPhysical", alpha = false,
        disabled = off("modules.damagetext.colorsOn"), label = L("Farbe: Physisch", "Colour: physical") },
    { type = "color", more = true, path = "modules.damagetext.colorSpell", alpha = false,
        disabled = off("modules.damagetext.colorsOn"), label = L("Farbe: Zauber", "Colour: spell") },
    { type = "color", more = true, path = "modules.damagetext.colorHeal", alpha = false,
        disabled = off("modules.damagetext.colorsOn"), label = L("Farbe: Heilung", "Colour: healing") },
    { type = "select", more = true, path = "modules.damagetext.selfOutline", values = DT.OUTLINES,
        label = L("Kontur", "Outline") },
    { type = "select", more = true, path = "modules.damagetext.selfShadow", values = DT.SHADOWS,
        label = L("Schatten", "Shadow") },
    { type = "toggle", more = true, path = "modules.damagetext.selfMonochrome", label = L("Monochrom", "Monochrome") },
}

for i = 1, #EVENTS do
    local setting = EVENTS[i][1]
    controls[#controls + 1] = { type = "toggle", more = true, reload = true, path = "modules.damagetext." .. setting,
        hidden = missing(setting), label = EVENTS[i][2] }
end
controls[#controls + 1] = { type = "select", more = true, reload = true, path = "modules.damagetext.floatMode",
    values = DT.FLOAT_MODES, hidden = missing("floatMode"), label = L("Richtung", "Direction") }

Schema.Add("damagetext", controls)

-- The second tab: crit, heal crit and kill texts (Texts.lua). Every default under modules.damagetext.texts has one control.
Schema.Page({ id = "damagetext.texts", parent = "damagetext", order = 10, icon = "damage", module = "damagetext",
    title = L("Krit- und Kill-Texte", "Crit and kill texts"), tab = "texts" })

local TP = "modules.damagetext.texts."

local ANIMS = {
    { "pop", L("Aufpoppen", "Pop") },
    { "slam", L("Einschlag", "Slam") },
    { "rise", L("Aufsteigen", "Rise") },
    { "shake", L("Zittern", "Shake") },
    { "pulse", L("Pulsieren", "Pulse") },
    { "fade", L("Einblenden", "Fade") },
}
local PLACES = {
    { "nameplate", L("An der Plakette", "On the nameplate") },
    { "fixed", L("Feste Position", "Fixed position") },
}

local function fontValues()
    local values = {}
    for _, font in ipairs(ns.CombatText.Fonts()) do
        values[#values + 1] = { font.id, font.label }
    end
    return values
end

-- Rows of one kind (crit, heal, kill).
local function kindRows(kind, title, withFlash)
    local base = TP .. kind .. "."
    local rows = {
        { type = "header", label = title },
        { type = "toggle", path = base .. "show", label = L("Anzeigen", "Show") },
        { type = "input", path = base .. "text", maxLength = 819, label = L("Texte", "Texts"),
            desc = L("Mehrere Texte mit / trennen.", "Separate several texts with /.") },
        { type = "color", path = base .. "color", alpha = false, label = L("Farbe", "Colour") },
        { type = "slider", path = base .. "size", min = 0.5, max = 3, step = 0.05, label = L("Größe", "Size") },
        { type = "select", more = true, path = base .. "font", values = fontValues, hidden = noFonts,
            label = L("Schrift", "Font") },
        { type = "toggle", more = true, path = base .. "gradient", label = L("Farbverlauf", "Gradient") },
        { type = "color", more = true, path = base .. "color2", alpha = false, disabled = off(base .. "gradient"),
            label = L("Zweite Farbe", "Second colour") },
        { type = "select", more = true, path = base .. "anim", values = ANIMS, label = L("Animation", "Animation") },
        { type = "slider", more = true, path = base .. "duration", min = 0.4, max = 3, step = 0.05,
            label = L("Dauer", "Duration") },
        { type = "slider", more = true, path = base .. "alpha", min = 0.2, max = 1, step = 0.05,
            label = L("Deckkraft", "Opacity") },
    }
    if withFlash then
        rows[#rows + 1] = { type = "toggle", more = true, path = base .. "flash", label = L("Bildschirmblitz", "Screen flash") }
    end
    return rows
end

local textControls = {
    { type = "toggle", path = TP .. "enabled", layoutItem = "crittexts",
        label = L("Krit- und Kill-Texte", "Crit and kill texts") },
    { type = "select", path = TP .. "place", values = PLACES, label = L("Ort", "Place") },
    { type = "action", button = L("Abspielen", "Play"), label = L("Vorschau", "Preview"),
        run = function() DT.Texts.Preview() end },
}
for _, rows in ipairs({ kindRows("crit", L("Krit", "Crit")), kindRows("heal", L("Heil-Krit", "Heal crit")),
    kindRows("kill", L("Kill", "Kill"), true) }) do
    for _, row in ipairs(rows) do
        textControls[#textControls + 1] = row
    end
end
local shared = {
    { type = "header", label = L("Anzeige", "Display") },
    { type = "slider", more = true, path = TP .. "plateSize", min = 0.6, max = 4.2, step = 0.05,
        label = L("Größe an der Plakette", "Size on the nameplate") },
    { type = "slider", more = true, path = TP .. "maxEffects", min = 1, max = 6, step = 1,
        label = L("Gleichzeitige Texte", "Texts at once") },
    { type = "slider", more = true, path = TP .. "spacing", min = 0, max = 120, step = 1, label = L("Abstand", "Spacing") },
    { type = "toggle", more = true, path = TP .. "combine", label = L("Zusammenfassen (x2)", "Combine (x2)") },
    { type = "toggle", more = true, path = TP .. "world", label = L("In der Welt", "In the world") },
    { type = "toggle", more = true, path = TP .. "dungeon", label = L("In Dungeons", "In dungeons") },
    { type = "toggle", more = true, path = TP .. "raid", label = L("In Schlachtzügen", "In raids") },
    { type = "toggle", more = true, path = TP .. "pvp", label = L("Im PvP", "In PvP") },
}
for _, row in ipairs(shared) do
    textControls[#textControls + 1] = row
end

Schema.Add("damagetext.texts", textControls)
