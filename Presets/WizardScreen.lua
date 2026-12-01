local ADDON, ns = ...

local L, Setup = ns.L, ns.Setup
local Kit, Cards = ns.Config.Kit, ns.SetupCards

-- Step "Bildschirm" of the setup wizard: Smart Layout (on or off, side, members), the HUD width on wide screens and the
-- performance level. The texts of HUD width and performance level come from WizardSteps.lua. Every change goes through
-- Setup.Choose with a copy of the pending value; the step never writes the database.

local RIGHT_X = 440 -- the column of HUD width and performance level

-- The members of Smart Layout with the module each one needs (the labels and locks of Config/PageSmartLayout.lua).
local MEMBERS = {
    { key = "minimap", label = L("Minimap", "Minimap"), module = "minimap" },
    { key = "tracker", label = L("Questtracker", "Quest tracker"), module = "skins" },
    { key = "damagemeter", label = L("Schadensmesser", "Damage meter"), module = "skins" },
    { key = "bars", label = L("Rechte Leisten", "Right bars"), module = "actionbars" },
    { key = "menuBlock", label = L("Mikromenü und Taschenleiste", "Micro menu and bag bar"), module = "actionbars" },
}

local function choice()
    return Setup.choice
end

-- True when the module is on in the pending choice (one the choice does not name shows its default).
local function moduleOn(id)
    local c = choice()
    local value = c and c.modules and c.modules[id]
    if value == nil then
        local m = ns.Modules.Get(id)
        return m == nil or m.default == true
    end
    return value == true
end

local function lockReason(member)
    if moduleOn(member.module) then
        return nil
    end
    local m = ns.Modules.Get(member.module)
    return string.format(L("Das Modul „%s“ ist aus.", "The module \"%s\" is off."), m and m.title or member.module)
end

-- A copy of the pending Smart Layout with one field changed.
local function changeSmart(edit)
    local old = choice().smart or { enabled = true, side = "right", members = {} }
    local copy = { enabled = old.enabled, side = old.side, members = {} }
    for key, value in pairs(old.members or {}) do
        copy.members[key] = value
    end
    edit(copy)
    Setup.Choose("smart", copy)
end

local function pick(field, value)
    return function()
        Setup.Choose(field, value)
    end
end

local function buttonRow(parent, count)
    local row = {}
    for i = 1, count do
        row[i] = Kit.Button(parent)
    end
    return row
end

local function screenStep(parent)
    Cards.Heading(parent, L("Bildschirm", "Screen"),
        L("Anordnung der Oberfläche und Leistung. Das lässt sich später in den Einstellungen ändern.",
            "How the interface is arranged and how much it may cost. You can change this later in the settings."))
    local step = { frame = parent, members = {}, extra = 0 }

    -- Smart Layout
    step.smartTitle = Cards.Line(parent, 0, -62, 400, "strong", "label", "text")
    step.smartTitle:SetText(L("Smart Layout", "Smart Layout"))
    step.enabled = Kit.Switch(parent)
    step.enabled.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -88)
    step.enabledLabel = Cards.Line(parent, 36, -90, 360, "strong", "body", "text")
    step.enabledLabel:SetText(L("Automatisch anordnen", "Arrange automatically"))
    step.enabledDesc = Cards.Line(parent, 0, -116, 400, "body", "small", "muted")
    step.enabledDesc:SetText(L("Minimap, Questtracker und Schadensmesser als eine Spalte.",
        "Minimap, quest tracker and damage meter as one column."))
    step.sideTitle = Cards.Line(parent, 0, -144, 400, "strong", "label", "text")
    step.sideTitle:SetText(L("Position", "Position"))
    step.side = buttonRow(parent, 2)
    for i, button in ipairs(step.side) do
        button.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 106, -166)
    end
    for i, member in ipairs(MEMBERS) do
        local y = -212 - (i - 1) * 40
        local row = { switch = Kit.Switch(parent) }
        row.switch.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, y)
        row.label = Cards.Line(parent, 36, y - 2, 360, "body", "body", "text")
        row.label:SetText(member.label)
        row.reason = Cards.Line(parent, 36, y - 20, 360, "body", "small", "warning")
        step.members[member.key] = row
    end

    -- HUD width (wide screens only) and performance level
    step.hudTitle = Cards.Line(parent, RIGHT_X, -62, 370, "strong", "label", "text")
    step.hudTitle:SetText(L("HUD-Breite", "HUD width"))
    step.huds = buttonRow(parent, 3)
    for i, button in ipairs(step.huds) do
        button.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X + (i - 1) * 124, -84)
    end
    step.hudDesc = Cards.Line(parent, RIGHT_X, -120, 370, "body", "small", "muted")
    step.perfTitle = Cards.Line(parent, RIGHT_X, -62, 370, "strong", "label", "text")
    step.perfTitle:SetText(L("Leistungsstufe", "Performance level"))
    step.perf = buttonRow(parent, 3)
    step.perfDesc = Cards.Line(parent, RIGHT_X, -62, 370, "body", "small", "muted")

    -- the performance block sits under the HUD width, or at the top when there is no HUD width to choose
    local function placePerf(top)
        step.perfTitle:ClearAllPoints()
        step.perfTitle:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X, top)
        for i, button in ipairs(step.perf) do
            button.frame:ClearAllPoints()
            button.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X + (i - 1) * 124, top - 22)
        end
        step.perfDesc:ClearAllPoints()
        step.perfDesc:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X, top - 58)
    end

    function step:Refresh()
        local c = choice()
        local smart = c.smart or { enabled = true, side = "right", members = {} }
        local on = smart.enabled ~= false
        self.enabled:Configure({ on = on, onChange = function(value)
            changeSmart(function(s)
                s.enabled = value
            end)
        end })
        for i, id in ipairs({ "right", "free" }) do
            self.side[i]:Configure({ label = id == "right" and L("Rechts", "Right") or L("Frei", "Free"), width = 100,
                primary = smart.side == id, enabled = on, run = function()
                    changeSmart(function(s)
                        s.side = id
                    end)
                end })
        end
        for _, member in ipairs(MEMBERS) do
            local row = self.members[member.key]
            local reason = lockReason(member)
            local locked = not on or reason ~= nil
            row.switch:Configure({ on = (smart.members or {})[member.key] == true, enabled = not locked,
                onChange = function(value)
                    changeSmart(function(s)
                        s.members[member.key] = value
                    end)
                end })
            row.label:SetText(member.label)
            row.reason:SetText(reason or "")
        end
        local wide = Setup.IsWide(c.width, c.height)
        self.hudTitle:SetShown(wide)
        self.hudDesc:SetShown(wide)
        for i, id in ipairs(Setup.HUD_IDS) do
            self.huds[i].frame:SetShown(wide)
            if wide then
                self.huds[i]:Configure({ label = Setup.HUD_TEXT[id][1], width = 118, primary = c.hudAspect == id,
                    run = pick("hudAspect", id) })
            end
        end
        self.hudDesc:SetText(wide and Setup.HUD_TEXT[c.hudAspect][2] or "")
        placePerf(wide and -170 or -62)
        for i, id in ipairs(Setup.PERF) do
            self.perf[i]:Configure({ label = Setup.PERF_TEXT[id][1], width = 118, primary = c.perfProfile == id,
                run = pick("perfProfile", id) })
        end
        self.perfDesc:SetText(Setup.PERF_TEXT[c.perfProfile][2])
    end
    return step
end

Setup.RegisterStep({ id = "screen", order = 30, build = screenStep,
    title = function() return L("Bildschirm", "Screen") end })
