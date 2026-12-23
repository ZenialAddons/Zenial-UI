local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema

-- Smart layout: the place of minimap, quest tracker and damage meter comes from one column (Layout/Stack.lua).
Schema.Page({ id = "smartlayout", parent = "layouts", order = 10, icon = "layout",
    title = L("Smart Layout", "Smart Layout"),
    desc = L("Minimap, Questtracker und Schadensmesser als eine Spalte.",
        "Minimap, quest tracker and damage meter as one column."),
})

-- The three switches "Position über ZENIAL UI" (minimap, quest tracker, damage meter) are rows of this page; their pages
-- (minimap, window styles) link here.
local POSITION_DESC = L("Verschieben im Layout-Editor von ZENIAL UI, nicht im Bearbeitungsmodus von Blizzard.",
    "Move it in ZENIAL UI's layout editor, not in Blizzard's Edit Mode.")
local POSITION_LABEL = {
    minimap = L("Minimap: Position über ZENIAL UI", "Minimap: position through ZENIAL UI"),
    tracker = L("Questtracker: Position über ZENIAL UI", "Quest tracker: position through ZENIAL UI"),
    damagemeter = L("Schadensmesser: Position über ZENIAL UI", "Damage meter: position through ZENIAL UI"),
}

-- The check box of an element is locked while the element cannot be placed by ZENIAL UI: its layout switch (the row
-- "Position über ZENIAL UI" of the element, further down on this page) is off, or its module does not run. Returns
-- the reason or nil.
local function lockReason(switchPath, moduleId, key)
    -- the damage meter of ZENIAL UI needs no switch of the skin: it is placed by the column as soon as its module runs
    if key == "damagemeter" and ns.Modules.IsActive("damagemeter") then
        return nil
    end
    if ns.DB.Get(switchPath) ~= true then
        return string.format(L("„%s“ ist aus. Weiter unten auf dieser Seite einschalten.",
            "\"%s\" is off. Switch it on further down on this page."), POSITION_LABEL[key])
    end
    if not ns.Modules.IsActive(moduleId) then
        local module = ns.Modules.Get(moduleId)
        return string.format(L("Das Modul „%s“ ist aus.", "The module \"%s\" is off."),
            module and module.title or moduleId)
    end
    return nil
end

local function memberRow(key, label, switchPath, moduleId)
    return { type = "toggle", path = "smart.members." .. key, label = label,
        disabled = function()
            return lockReason(switchPath, moduleId, key) ~= nil
        end,
        desc = function()
            return lockReason(switchPath, moduleId, key)
        end }
end

local function customOnly()
    return ns.Controls.Value("smart.density") ~= "custom"
end

local function openPage(pageId)
    return function()
        ns.Config.Open(pageId)
    end
end

Schema.Add("smartlayout", {
    { type = "toggle", path = "smart.enabled", protected = true,
        label = L("Automatisch anordnen", "Arrange automatically") },
    { type = "select", path = "smart.side", protected = true, label = L("Position", "Position"),
        values = {
            { "right", L("Rechts", "Right") },
            { "free", L("Frei", "Free"),
                L("Das oberste Element steht, wo du es hinstellst, die anderen hängen darunter.",
                    "The top element stands where you put it, the others hang below it.") },
        } },
    { type = "select", path = "smart.density", protected = true, label = L("Darstellung", "Display"),
        values = {
            { "compact", L("Kompakt", "Compact"), L("Breite 220, Abstand 2.", "Width 220, gap 2.") },
            { "standard", L("Standard", "Standard"), L("Breite 260, Abstand 4.", "Width 260, gap 4.") },
            { "custom", L("Individuell", "Custom") },
        } },
    { type = "slider", menu = true, path = "smart.width", min = 200, max = 340, step = 10, protected = true,
        label = L("Breite", "Width"), hidden = customOnly },
    { type = "slider", menu = true, path = "smart.gap", min = 0, max = 12, step = 1, protected = true,
        label = L("Abstand", "Gap"), hidden = customOnly },
    memberRow("minimap", L("Minimap", "Minimap"), "modules.minimap.moveInLayout", "minimap"),
    memberRow("tracker", L("Questtracker", "Quest tracker"), "modules.skins.trackerLayout", "skins"),
    memberRow("damagemeter", L("Schadensmesser", "Damage meter"), "modules.skins.damagemeterLayout", "skins"),
    -- the right-hand bars 4 and 5 as a lane of the column; locked while the action bar module does not run
    { type = "toggle", path = "smart.members.bars", label = L("Rechte Leisten", "Right bars"),
        disabled = function()
            return not ns.Modules.IsActive("actionbars")
        end,
        desc = function()
            if ns.Modules.IsActive("actionbars") then
                return nil
            end
            local module = ns.Modules.Get("actionbars")
            return string.format(L("Das Modul „%s“ ist aus.", "The module \"%s\" is off."),
                module and module.title or "actionbars")
        end },
    -- the bars of the lane one under the other: the quest tracker and the damage meter get the width that frees
    { type = "toggle", path = "smart.barsStacked", protected = true,
        label = L("Rechte Leisten untereinander", "Right bars stacked"),
        disabled = function()
            return not ns.Modules.IsActive("actionbars") or ns.Controls.Value("smart.members.bars") ~= true
        end },
    -- micro menu and bag bar as one pair at the end of the column; locked while the action bar module does not run, the
    -- reason when the two rows cannot form the block
    { type = "toggle", path = "smart.members.menuBlock", label = L("Mikromenü und Taschenleiste", "Micro menu and bag bar"),
        disabled = function()
            return not ns.Modules.IsActive("actionbars")
        end,
        desc = function()
            if not ns.Modules.IsActive("actionbars") then
                local module = ns.Modules.Get("actionbars")
                return string.format(L("Das Modul „%s“ ist aus.", "The module \"%s\" is off."),
                    module and module.title or "actionbars")
            end
            local block = ns.AB and ns.AB.MenuBlock
            return block and block.Reason() or nil
        end },
    { type = "slider", path = "smart.opacity", min = 0, max = 100, step = 5,
        label = L("Deckkraft", "Opacity") },
    { type = "action", button = L("Öffnen", "Open"), label = L("Layout bearbeiten", "Edit layout"),
        desc = function()
            local ok, why = ns.Config.Kit.EditorState()
            return not ok and why or nil
        end,
        disabled = function()
            return not ns.Config.Kit.EditorState()
        end,
        run = function()
            ns.Config.Kit.OpenEditor()
        end },

    { type = "toggle", path = "smart.matchWidth", protected = true,
        label = L("Gleiche Breite", "Same width") },
    { type = "toggle", path = "smart.avoidBars", protected = true,
        label = L("Aktionsleisten ausweichen", "Keep clear of action bars") },
    { type = "toggle", path = "smart.meterBottom", protected = true,
        label = L("Schadensmesser unten halten", "Keep the damage meter at the bottom") },
    { type = "toggle", path = "modules.minimap.moveInLayout", protected = true,
        label = POSITION_LABEL.minimap, desc = POSITION_DESC },
    { type = "toggle", path = "modules.skins.trackerLayout", protected = true,
        label = POSITION_LABEL.tracker, desc = POSITION_DESC },
    { type = "toggle", path = "modules.skins.damagemeterLayout", protected = true,
        label = POSITION_LABEL.damagemeter, desc = POSITION_DESC,
        hidden = function()
            return ns.Modules.IsActive("damagemeter")
        end },
    { type = "action", button = L("Öffnen", "Open"),
        label = L("Form, Zonentext und Schaltflächen der Minimap", "Shape, zone text and buttons of the minimap"),
        run = openPage("minimap") },
    { type = "action", button = L("Öffnen", "Open"),
        label = L("Kopfzeile und Aussehen des Questtrackers", "Header and look of the quest tracker"),
        run = openPage("skins") },
})
