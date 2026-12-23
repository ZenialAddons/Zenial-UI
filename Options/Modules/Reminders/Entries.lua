local ADDON, ns = ...

local L, E, Schema, RM = ns.L, ns.E, ns.Schema, ns.RM
if not (RM and RM.Eval) then
    return -- the module is not loaded (tests that leave it out): no page
end
local Ev = RM.Eval

local floor, pairs, next, sort = math.floor, pairs, next, table.sort

-- The tab "Einträge" of the reminder page: one row per entry of the shared buff data, in the order of the data, under the
-- heading of its kind (the class, gathering and camp, consumables). The row is a choice "Aus" or one of the four bars, so on/off
-- and the bar are one look; the warning time sits in the "⋮" of the row. The rows are registered once for every class and
-- hide what does not apply to the character (other classes; consumables marked `more` until they are used or set), so the
-- search finds every entry by name. Nothing is stored here: the module's functions write only what differs from the default
-- (RM.SetOn, RM.SetBar, RM.SetWarn) and remove it again on reset.

local ENTRIES = "modules.reminders.entries" -- the open map: the path the rows react to (every write of an entry changes it)
local PAGE = "reminders.entries"

Schema.Page({ id = PAGE, parent = "reminders", order = 50, icon = "afk", module = "reminders",
    title = L("Einträge", "Entries"),
    desc = L("Es erinnert nur, was dein Charakter erlernt hat.", "Only what your character has learned reminds you.") })

local CLASS_NAME = {
    WARRIOR = { "Krieger", "Warrior" }, PALADIN = { "Paladin", "Paladin" }, PRIEST = { "Priester", "Priest" },
    SHAMAN = { "Schamane", "Shaman" }, DRUID = { "Druide", "Druid" }, ROGUE = { "Schurke", "Rogue" },
    MAGE = { "Magier", "Mage" }, WARLOCK = { "Hexenmeister", "Warlock" }, HUNTER = { "Jäger", "Hunter" },
}

local function className(class)
    local t = CLASS_NAME[class]
    return t and L(t[1], t[2]) or class
end

-- Values ---------------------------------------------------------------------------------------------------------------------

-- "Aus" and the four bars by their names (an own name too).
local function barValues()
    local out = { { "off", L("Aus", "Off") } }
    for n = 1, RM.BARS do
        out[#out + 1] = { RM.KEY[n], RM.Title(n) }
    end
    return out
end

local WARN_STEPS = { 10, 30, 60, 120, 180, 300, 600, 900, 1800 }

local function warnText(seconds)
    if seconds < 60 then
        return string.format(L("%d s", "%d s"), seconds)
    end
    if seconds % 60 == 0 then
        return string.format(L("%d min", "%d min"), seconds / 60)
    end
    return string.format(L("%d:%02d min", "%d:%02d min"), floor(seconds / 60), seconds % 60)
end

-- "Automatisch" and the steps; an own value of another size (taken over from ZENIAL Utility) stands among them.
local function warnValues(key)
    return function()
        local own = RM.Warn(key)
        local out = { { 0, L("Automatisch", "Automatic") } }
        local placed = own == nil
        for i = 1, #WARN_STEPS do
            local s = WARN_STEPS[i]
            if not placed and own <= s then
                placed = true
                if own < s then
                    out[#out + 1] = { own, warnText(own) }
                end
            end
            out[#out + 1] = { s, warnText(s) }
        end
        if not placed then
            out[#out + 1] = { own, warnText(own) }
        end
        return out
    end
end

-- What "Automatisch" means for the entry (Evaluate.lua: weapons 3 min, auras by their duration).
local function warnDesc(rec)
    if rec.data.kind == "weapon" then
        return L("Automatisch: 3 Minuten vor dem Ablauf.", "Automatic: 3 minutes before it runs out.")
    end
    return L("Automatisch: je nach Dauer 10 Sekunden, 3 oder 5 Minuten vor dem Ablauf.",
        "Automatic: depending on the duration 10 seconds, 3 or 5 minutes before it runs out.")
end

-- Rows ---------------------------------------------------------------------------------------------------------------------------

-- Shown while the entry belongs to the character's catalogue; an entry marked `more` only once it is used, on or set.
local function hiddenRule(rec)
    local key, more = rec.key, rec.data.more == true
    return function()
        if RM.Record(key) == nil then
            return true
        end
        if not more then
            return false
        end
        return not (RM.Row(key) ~= nil or RM.Used()[key] == true)
    end
end

-- Beside the choice: an entry the character has not learned, or one that is on but sits on a bar that is switched off.
local function stateBadge(rec)
    local data = rec.data
    return function()
        if not Ev.IsLearned(Ev.Client, data) then
            return L("nicht erlernt", "not learned"), "muted"
        end
        if RM.IsOn(rec) then
            local cfg = RM.BarCfg(RM.BarIndex(RM.BarOf(rec)))
            if cfg and cfg.enabled ~= true then
                return L("Leiste ist aus", "Bar is off"), "warning"
            end
        end
    end
end

local function shown(rec)
    return RM.IsOn(rec) and RM.BarOf(rec) or "off"
end

-- The choice "Aus" or a bar. Choosing what is already shown changes nothing; "Aus" is stored as off (it beats "used once"),
-- a bar switches the entry on only when it is not on already, and the bar of the data is not stored.
local function entryRow(rec)
    local key = rec.key
    local hidden = hiddenRule(rec)
    local row = { type = "select", path = ENTRIES, label = Ev.Title(Ev.Client, rec), values = barValues, hidden = hidden,
        badge = stateBadge(rec), watch = ENTRIES, entry = key, wide = true,
        get = function()
            return shown(rec)
        end,
        set = function(value)
            if value == shown(rec) then
                return
            end
            if value == "off" then
                RM.SetOn(key, false)
                return
            end
            if not RM.IsOn(rec) then
                RM.SetOn(key, nil)
                if not RM.IsOn(rec) then
                    RM.SetOn(key, true)
                end
            end
            RM.SetBar(key, value)
        end,
        isDefault = function()
            local stored = RM.Row(key)
            return stored == nil or (stored.on == nil and stored.bar == nil)
        end,
        reset = function()
            RM.SetOn(key, nil)
            RM.SetBar(key, nil)
        end }
    local out = { row }
    if rec.data.kind ~= "tracking" then
        out[2] = { type = "select", menu = true, path = ENTRIES, label = L("Vorwarnzeit", "Warning time"),
            desc = warnDesc(rec), values = warnValues(key), hidden = hidden,
            get = function()
                return RM.Warn(key) or 0
            end,
            set = function(value)
                RM.SetWarn(key, value ~= 0 and value or nil)
            end,
            isDefault = function()
                return RM.Warn(key) == nil
            end,
            reset = function()
                RM.SetWarn(key, nil)
            end }
    end
    return out
end

local controls = {}

local function add(list)
    for i = 1, #list do
        controls[#controls + 1] = list[i]
    end
end

local function section(class, kind)
    local list = RM.Catalog(class)
    for i = 1, #list do
        if list[i].section == kind then
            add(entryRow(list[i]))
        end
    end
end

-- the classes in a fixed order: the rows of every class are registered, the other classes' rows hide
local classes = {}
for class in pairs(ns.BuffData and ns.BuffData.classes or {}) do
    classes[#classes + 1] = class
end
sort(classes)
for i = 1, #classes do
    local class = classes[i]
    controls[#controls + 1] = { type = "header", label = className(class), hidden = function()
        return RM.Class() ~= class
    end }
    section(class, "class")
end

controls[#controls + 1] = { type = "header", label = L("Sammeln und Lager", "Gathering and camp") }
section("GENERAL", "general")

controls[#controls + 1] = { type = "header", label = L("Verbrauchsmaterial", "Consumables") }
controls[#controls + 1] = { type = "text",
    text = L("Verbrauchsmaterial schaltet sich nach dem ersten Benutzen selbst ein.",
        "Consumables switch themselves on after the first use.") }
section("GENERAL", "consumables")
controls[#controls + 1] = { type = "action", button = L("Vergessen", "Forget"), wide = true,
    label = L("Benutztes Verbrauchsmaterial vergessen", "Forget used consumables"),
    desc = L("Gilt für diesen Charakter: Es schaltet sich erst beim nächsten Benutzen wieder ein.",
        "Applies to this character: it switches on again only with the next use."),
    hidden = function()
        return next(RM.Used()) == nil
    end,
    run = function()
        RM.ForgetUsed()
        E.Fire("ZUI_REMINDERS_USED")
    end }

Schema.Add(PAGE, controls)

-- An entry used for the first time (or forgotten) shows or hides rows: the open page lays itself out again, in the next frame
-- (the event may come from a click on a row of the page). Nothing happens while the window is closed or elsewhere.
local function relayout()
    local Config = ns.Config
    local W = Config and Config.W
    if W and W.frame:IsShown() and not W.searching and Config.GetPage() == PAGE then
        Config.Render(true)
    end
end

E.On("ZUI_REMINDERS_USED", function()
    E.NextFrame("reminders.entries.page", relayout)
end, "reminders.page")
