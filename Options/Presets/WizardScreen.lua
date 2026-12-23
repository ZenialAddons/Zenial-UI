local ADDON, ns = ...

local L, Setup, Presets = ns.L, ns.Setup, ns.Presets
local Kit, Cards = ns.Config.Kit, ns.SetupCards

-- Step "Anzeige und Bildschirm" of the setup wizard (after "Anpassen"): density, size, performance level, the HUD width on
-- wide screens, the PvP emphasis and Smart Layout (on or off, side, members; the members fold away while it is off) on the
-- left, the large preview of the whole screen on the right. The role is chosen once, on the first step. The texts of size, HUD
-- width and performance level come from WizardSteps.lua. Every change goes through Setup.Choose with a copy of the pending
-- value; the step never writes the database.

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

local CW = Setup.CONTENT_W
local LEFT_W = 500
local RIGHT_X = LEFT_W + 24
local RIGHT_W = CW - RIGHT_X
local STAGE_H = math.floor(RIGHT_W * 9 / 16)
local BLOCK = 84 -- one block: title, buttons, up to two lines of text
local MEMBER_W = math.floor(LEFT_W / 2)

-- One block of the left column: a title, a row of buttons and a line under them, at the top `y`.
local function block(parent, y, count, title)
    local b = { title = Cards.Line(parent, 0, y, LEFT_W, "strong", "label", "text"), buttons = buttonRow(parent, count) }
    b.title:SetText(title)
    for i, button in ipairs(b.buttons) do
        button.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 124, y - 22)
    end
    b.desc = Cards.Line(parent, 0, y - 52, LEFT_W, "body", "small", "muted")
    return b
end

local function screenStep(parent)
    Cards.Heading(parent, L("Anzeige und Bildschirm", "Display and screen"),
        L("Alles lässt sich später in den Einstellungen ändern.", "You can change all of it later in the settings."))
    local step = { frame = parent, members = {}, extra = 0 }

    -- the left column: density, size, performance level, the HUD width of wide screens, the PvP emphasis and Smart Layout
    step.density = block(parent, -58, #Presets.DENSITIES, L("Dichte", "Density"))
    step.size = block(parent, -58 - BLOCK, 4, L("Größe der Oberfläche", "Size of the interface"))
    step.perf = block(parent, -58 - 2 * BLOCK, #Setup.PERF, L("Leistungsstufe", "Performance level"))
    step.hud = block(parent, -58 - 3 * BLOCK, #Setup.HUD_IDS, L("HUD-Breite", "HUD width"))
    step.pvp = Kit.Switch(parent)
    step.pvpLabel = Cards.Line(parent, 40, 0, LEFT_W - 40, "strong", "body", "text")
    step.pvpLabel:SetText(L("PvP-Hervorhebungen", "PvP emphasis"))
    step.pvpDesc = Cards.Line(parent, 40, 0, LEFT_W - 40, "body", "small", "muted")
    step.pvpDesc:SetWordWrap(false)

    -- Smart Layout (the name of its page in the settings): the switch, the side and the members; placed under the PvP emphasis
    step.smartTitle = Cards.Line(parent, 0, 0, 200, "strong", "label", "text")
    step.smartTitle:SetText(L("Smart Layout", "Smart Layout"))
    step.enabled = Kit.Switch(parent)
    step.enabledLabel = Cards.Line(parent, 40, 0, LEFT_W - 40, "strong", "body", "text")
    step.enabledLabel:SetText(L("Automatisch anordnen", "Arrange automatically"))
    step.enabledDesc = Cards.Line(parent, 40, 0, LEFT_W - 40, "body", "small", "muted")
    step.enabledDesc:SetText(L("Minimap, Questtracker und Schadensmesser als eine Spalte.",
        "Minimap, quest tracker and damage meter as one column."))
    step.side = buttonRow(parent, 2)
    -- the members, in two columns; folded away while Smart Layout is off
    for _, member in ipairs(MEMBERS) do
        local r = { switch = Kit.Switch(parent) }
        r.label = Cards.Line(parent, 0, 0, MEMBER_W - 48, "body", "body", "text")
        r.label:SetText(member.label)
        r.label:SetWordWrap(false)
        r.reason = Cards.Line(parent, 0, 0, MEMBER_W - 48, "body", "small", "warning")
        r.reason:SetWordWrap(false)
        step.members[member.key] = r
    end
    -- the caption under the preview: design, role, situation, modules and Smart Layout of the draft
    step.caption = Cards.Line(parent, RIGHT_X, -(58 + STAGE_H + 8), RIGHT_W, "body", "small", "muted")
    step.caption:SetWordWrap(false)

    -- puts a font string or a control at x, y (from the top left of the step)
    local function at(region, x, y)
        region:ClearAllPoints()
        region:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    end
    step.At = at

    function step:Refresh()
        local c = choice()
        -- density
        for i, def in ipairs(Presets.DENSITIES) do
            self.density.buttons[i]:Configure({ label = def.title, width = 118, primary = c.density == def.key,
                run = pick("density", def.key) })
            if c.density == def.key then
                self.density.desc:SetText(c.densityCustom and L("Deine eigene Auswahl wird ersetzt.",
                    "Your own selection will be replaced.") or def.desc)
            end
        end
        -- size: a size the screen has no room for cannot be picked
        for i = 1, 4 do
            self.size.buttons[i]:Configure({ label = Setup.SIZE_TEXT[i][1], width = 118, primary = c.sizeStep == i,
                enabled = Presets.CheckChoice(c, i), run = pick("sizeStep", i) })
        end
        self.size.desc:SetText(Setup.SIZE_TEXT[c.sizeStep][2])
        for i, id in ipairs(Setup.PERF) do
            self.perf.buttons[i]:Configure({ label = Setup.PERF_TEXT[id][1], width = 118, primary = c.perfProfile == id,
                run = pick("perfProfile", id) })
        end
        self.perf.desc:SetText(Setup.PERF_TEXT[c.perfProfile][2])
        local wide = Setup.IsWide(c.width, c.height)
        self.hud.title:SetShown(wide)
        self.hud.desc:SetShown(wide)
        for i, id in ipairs(Setup.HUD_IDS) do
            self.hud.buttons[i].frame:SetShown(wide)
            if wide then
                self.hud.buttons[i]:Configure({ label = Setup.HUD_TEXT[id][1], width = 118, primary = c.hudAspect == id,
                    run = pick("hudAspect", id) })
            end
        end
        self.hud.desc:SetText(wide and Setup.HUD_TEXT[c.hudAspect][2] or "")
        -- PvP emphasis: part of the PvP arrangement; for the others a choice of its own
        local pvpY = wide and -58 - 4 * BLOCK or -58 - 3 * BLOCK
        at(self.pvp.frame, 0, pvpY)
        at(self.pvpLabel, 40, pvpY - 2)
        at(self.pvpDesc, 40, pvpY - 20)
        local tactical = c.style == "tactical"
        self.pvp:Configure({ on = tactical or c.mode == "pvp", enabled = not tactical, onChange = function(value)
            Setup.Choose("mode", value and "pvp" or "solo")
        end })
        self.pvpDesc:SetText(tactical and L("Gehört zur Anordnung „PvP-Fokus“.", "Part of the “PvP focus” arrangement.")
            or L("Gegner-Castbars, Auren und Namensplaketten deutlicher.", "Clearer enemy cast bars, auras and nameplates."))
        -- Smart Layout, under the PvP emphasis
        local smartY = pvpY - 56
        at(self.smartTitle, 0, smartY)
        at(self.enabled.frame, 0, smartY - 24)
        at(self.enabledLabel, 40, smartY - 26)
        at(self.enabledDesc, 40, smartY - 44)
        for i, button in ipairs(self.side) do
            button.frame:ClearAllPoints()
            button.frame:SetPoint("TOPRIGHT", parent, "TOPLEFT", LEFT_W - (2 - i) * 106, smartY + 4)
        end
        for i, member in ipairs(MEMBERS) do
            local row = self.members[member.key]
            local col, line = (i - 1) % 2, math.floor((i - 1) / 2)
            local x, y = col * MEMBER_W, smartY - 72 - line * 40
            at(row.switch.frame, x, y)
            at(row.label, x + 40, y - 2)
            at(row.reason, x + 40, y - 20)
        end
        local smart = c.smart or { enabled = true, side = "right", members = {} }
        local on = smart.enabled ~= false
        self.enabled:Configure({ on = on, onChange = function(value)
            changeSmart(function(s)
                s.enabled = value
            end)
        end })
        for i, id in ipairs({ "right", "free" }) do
            self.side[i].frame:SetShown(on)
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
            row.switch.frame:SetShown(on)
            row.label:SetShown(on)
            row.reason:SetShown(on)
            row.switch:Configure({ on = (smart.members or {})[member.key] == true, enabled = reason == nil,
                onChange = function(value)
                    changeSmart(function(s)
                        s.members[member.key] = value
                    end)
                end })
            row.label:SetText(member.label)
            row.reason:SetText(reason or "")
        end
        self.stage = Setup.ShowStage(parent, RIGHT_X, -58, RIGHT_W, STAGE_H, true)
        self.preview = self.stage.blocks
        local plan = Setup.Plan()
        self.caption:SetText(plan and plan.ok and Setup.PreviewCaption(c, plan) or "")
    end
    return step
end

-- Shown after "Anpassen" only: the quick way ("So verwenden") goes from the first step to the check.
Setup.RegisterStep({ id = "screen", order = 30, build = screenStep, visible = function() return Setup.detail == true end,
    title = function() return L("Anzeige und Bildschirm", "Display and screen") end })
