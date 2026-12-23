local ADDON, ns = ...

local L, E, DB, Schema, RM = ns.L, ns.E, ns.DB, ns.Schema, ns.RM
if not (RM and RM.Group and RM.GroupButton) then
    return -- the module is not loaded (tests that leave it out): no page
end
local Grp = RM.Group

-- The tab "Gruppe" of the reminder page (GROUP-BUFF-PLAN.md section 4): the button that buffs the group, for a paladin the
-- blessing of each class (the same choice the wheel makes, stored per character), and the count on the bars that applies while the
-- button is off. A class without group buffs gets one sentence instead of rows that do nothing.

local PAGE = "reminders.group"
local BASE = "modules.reminders.groupBuff."
local AUTO = "auto"

Schema.Page({ id = PAGE, parent = "reminders", order = 40, icon = "group", module = "reminders",
    title = L("Gruppe", "Group"),
    desc = L("Ein Knopf, der deine Gruppe der Reihe nach bufft.", "A button that buffs your group one after the other.") })

local function noBuffs()
    return not Grp.HasClass()
end

local function buttonOff()
    return DB.Get(BASE .. "enabled") ~= true
end

local function noPaladin()
    return RM.Class() ~= "PALADIN"
end

local size = RM.LIMITS.groupSize
local controls = {
    { type = "header", label = L("Knopf", "Button") },
    { type = "text", text = L("Deine Klasse hat keine Buffs für die Gruppe.", "Your class has no buffs for the group."),
        hidden = function()
            return not noBuffs()
        end },
    { type = "toggle", path = BASE .. "enabled", layoutItem = RM.GroupButton.ID, hidden = noBuffs,
        label = L("Gruppenbuff-Knopf", "Group buff button"),
        desc = L("Linksklick bufft das nächste Gruppenmitglied, Rechtsklick öffnet die Übersicht.",
            "Left click buffs the next group member, right click opens the overview.") },
    { type = "toggle", path = BASE .. "greater", hidden = noBuffs, disabled = buttonOff,
        label = L("Gruppenversion verwenden", "Use the group version"),
        desc = L("Ab drei fehlenden Buffs, wenn das Reagenz in der Tasche liegt.",
            "From three missing buffs on, when the reagent is in your bags.") },
    { type = "toggle", path = BASE .. "hideDone", hidden = noBuffs, disabled = buttonOff,
        label = L("Nur zeigen, wenn etwas fehlt", "Show only while something is missing") },
    { type = "slider", path = BASE .. "size", min = size[1], max = size[2], step = 1, unit = "px", hidden = noBuffs,
        disabled = buttonOff, label = L("Größe", "Size") },
    { type = "links", label = L("Taste für den Knopf", "Key for the button"), hidden = noBuffs,
        items = { { label = L("Tastenbelegung", "Key bindings"), page = "actionbars" } } },
    { type = "header", label = L("Ohne den Knopf", "Without the button"), hidden = noBuffs },
    { type = "toggle", path = "modules.reminders.group", hidden = noBuffs, disabled = function()
            return not buttonOff()
        end,
        label = L("Gruppe auf den Leisten mitzählen", "Count the group on the bars"),
        desc = L("Zeigt, wie vielen Gruppenmitgliedern in Reichweite deine Stärkung fehlt, solange der Knopf aus ist.",
            "Shows how many group members in range lack your buff, while the button is off.") },
}

-- The blessings ---------------------------------------------------------------------------------------------------------------------

-- Automatic and every learned blessing; a stored choice that is not learned now stands among them.
local function blessingValues(class)
    return function()
        local read = Grp.Client
        local own = Grp.ClassChoice(class)
        local out = { { AUTO, L("Automatisch", "Automatic") } }
        local list = ns.BuffData and ns.BuffData.blessings or {}
        for i = 1, #list do
            local chain = list[i].ranks[1]
            local learned = list[i].key == own
            for r = 1, #chain do
                learned = learned or read.playerSpell(chain[r])
            end
            if learned then
                out[#out + 1] = { list[i].key, read.spellName(chain[1]) or list[i].key }
            end
        end
        return out
    end
end

-- The rows that depend on the choices appear and disappear: the open page lays itself out again.
local function relayout()
    local Config = ns.Config
    local W = Config and Config.W
    if W and W.frame:IsShown() and not W.searching and Config.GetPage() == PAGE then
        Config.Render(true)
    end
end

local function changed()
    RM.GroupButton.Now()
    E.NextFrame("reminders.group.page", relayout)
end

controls[#controls + 1] = { type = "header", label = L("Segen je Klasse", "Blessing per class"), hidden = noPaladin }
for i = 1, #RM.CLASSES do
    local class = RM.CLASSES[i]
    controls[#controls + 1] = { type = "select", label = RM.ClassName(class), values = blessingValues(class), hidden = noPaladin,
        disabled = buttonOff,
        get = function()
            return Grp.ClassChoice(class) or AUTO
        end,
        set = function(value)
            if Grp.SetClass(class, value ~= AUTO and value or nil) then
                changed()
            end
        end,
        isDefault = function()
            return Grp.ClassChoice(class) == nil
        end,
        reset = function()
            if Grp.ResetClass(class) then
                changed()
            end
        end }
end
controls[#controls + 1] = { type = "action", button = L("Vergessen", "Forget"), wide = true,
    label = L("Eigene Wahl vergessen", "Forget own choices"),
    desc = L("Gilt für diesen Charakter, auch für einzelne Spieler.", "Applies to this character, single players included."),
    hidden = function()
        local classes, units = Grp.Stores()
        return noPaladin() or next(classes) == nil and next(units) == nil
    end,
    run = function()
        Grp.ForgetAll()
        changed()
    end }

Schema.Add(PAGE, controls)

-- The quick settings of the layout editor's properties panel.
local Panel = ns.Editor and ns.Editor.Panel
if Panel and Panel.RegisterSettings then
    Panel.RegisterSettings(RM.GroupButton.ID, function()
        return { Panel.PathEntry("size", L("Größe", "Size"), BASE .. "size", size[1], size[2]) }
    end, PAGE)
end
