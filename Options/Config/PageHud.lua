local ADDON, ns = ...

local C, D, DB, L, Config, Schema, Controls = ns.C, ns.D, ns.DB, ns.L, ns.Config, ns.Schema, ns.Controls
local Kit = Config.Kit

-- HUD: what stands in the middle of the screen during combat, on one page. The density (the same buttons as on the Start page)
-- and one row per element: a check mark, the visibility and a link to the settings of the element. The rows read the settings
-- of the profile (DB.Base) and write the same paths as the module pages; a switch that is locked in combat or needs a
-- reload says so like on its own page (it takes the flags from the settings row of the module page). Nothing is stored here.

Schema.Page({ id = "hud", parent = "layouts", order = 20, icon = "layout",
    title = L("HUD", "HUD"),
    desc = L("Was im Kampf in der Mitte steht.", "What sits in the middle during combat.") })

local ROW_H = Controls.COMPACT_H
local SELECT_W = 170
local LINK_W = 100 -- every link has the same slot, so the texts start at the same place
local GAP = 14

-- The elements, in the order of the table. `on`: the path of the check mark (none: the element has no switch of its own);
-- `visibility`: the path of the choice; `fixed`: the text for an element that cannot be changed; `module`: the module that has
-- to be on. The settings page of a row is `page`, else the page that holds its `on` (else its `visibility`) setting.
local function groupTitle(n)
    local title = DB.Base("modules.cooldowns.groups." .. n .. ".title")
    if type(title) == "string" and title ~= "" then
        return string.format(L("Cooldown-Gruppe %d: %s", "Cooldown group %d: %s"), n, title)
    end
    return string.format(L("Cooldown-Gruppe %d", "Cooldown group %d"), n)
end

local function rowSpecs()
    local out = {
        { id = "classbar", module = "classbar", visibility = "modules.classbar.visibility",
            title = function() return L("Klassenleiste", "Class bar") end },
        { id = "castbar", module = "castbars", on = "modules.castbars.player.enabled",
            title = function() return L("Castbar Spieler", "Player cast bar") end,
            fixed = function() return L("Beim Zaubern", "While casting") end },
    }
    for n = 1, 4 do
        local base = "modules.cooldowns.groups." .. n .. "."
        out[#out + 1] = { id = "group" .. n, module = "cooldowns", on = base .. "enabled", visibility = base .. "visibility",
            layoutItem = "cooldowns" .. n, title = function() return groupTitle(n) end }
    end
    out[#out + 1] = { id = "procs", module = "cooldowns", on = "modules.cooldowns.procs.enabled", layoutItem = "procs",
        visibility = "modules.cooldowns.procs.visibility", title = function() return L("Hinweisreihe", "Alert row") end }
    out[#out + 1] = { id = "trackedbuffs", module = "cooldowns", on = "modules.cooldowns.trackedBuffs.enabled",
        layoutItem = "trackedbuffs", visibility = "modules.cooldowns.trackedBuffs.visibility",
        title = function() return L("Verfolgte Stärkungseffekte", "Tracked buffs") end }
    out[#out + 1] = { id = "trackedbars", module = "cooldowns", on = "modules.cooldowns.trackedBars.enabled",
        layoutItem = "trackedbars", visibility = "modules.cooldowns.trackedBars.visibility",
        title = function() return L("Verfolgte Leisten", "Tracked bars") end }
    -- the page of the forecast is a page of its own, the schema does not list its settings
    out[#out + 1] = { id = "dots", module = "dots", page = "dots", on = "modules.dots.target",
        title = function() return L("DoT-Prognose", "DoT forecast") end,
        fixed = function() return L("Immer", "Always") end }
    return out
end

local function moduleOn(id)
    return DB.Base("modules." .. id .. ".enabled") == true
end

-- A row exists when the settings page of the element does.
local function pageOf(spec)
    local pageId = spec.page or Schema.Find(spec.on or spec.visibility)
    return pageId and Schema.IsVisible(pageId) and pageId or nil
end

-- A row ----------------------------------------------------------------------------------------------------------------------------

local Row = {}
Row.__index = Row

function Row:Set(spec)
    local off = not moduleOn(spec.module)
    local f = self.frame
    self.spec = spec
    self.page = off and Kit.ModulePage(spec.module) or pageOf(spec)
    self.link:Set(off and L("Modul", "Module") or L("Einstellungen", "Settings"))
    self.link.frame:SetWidth(LINK_W)
    local reserve = LINK_W + GAP

    -- the choice, or the text that stands in its place
    local values, visibility = nil, spec.visibility
    if visibility then
        local _, def = Schema.Find(visibility)
        values = def and Controls.Values(def) or {}
    end
    self.select.frame:SetShown(not off and visibility ~= nil)
    if not off and visibility then
        self.select:Configure({ values = values, current = DB.Base(visibility), onPick = function(value)
            DB.Set(visibility, value)
        end })
    end
    local text = off and L("Modul aus", "Module off") or (spec.fixed and spec.fixed()) or nil
    self.fixed:SetText(text or "")
    self.fixed:SetShown(text ~= nil)
    reserve = reserve + SELECT_W + GAP

    -- the check mark, or a plain label for an element without a switch of its own
    local title = spec.title()
    self.label:SetText(title)
    Kit.SetColor(self.label, off and "muted" or "text")
    self.label:SetShown(spec.on == nil)
    if spec.on then
        if not self.toggle then
            self.toggle = Controls.Acquire("toggle", f)
        end
        local c = self.toggle
        local _, schemaDef = Schema.Find(spec.on)
        local path = spec.on
        c:Bind({ type = "toggle", label = title, path = path,
            get = function()
                return DB.Base(path) == true
            end,
            set = function(value)
                DB.Set(path, value)
            end,
            protected = schemaDef and schemaDef.protected or nil, reload = schemaDef and schemaDef.reload or nil,
            layoutItem = spec.layoutItem, -- the hint "Hidden in the active layout" (Controls.lua)
            disabled = off and function() return true end or nil })
        c.frame:ClearAllPoints()
        c.frame:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
        c.frame:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -reserve, 0)
        c.frame:Show()
    elseif self.toggle then
        self.toggle.frame:Hide()
    end
end

local function newRow(parent)
    local r = setmetatable({ frame = CreateFrame("Frame", nil, parent) }, Row)
    local f = r.frame
    r.link = Controls.Link(f, function()
        if r.page then
            Config.Select(r.page)
        end
    end)
    r.link.frame:SetPoint("RIGHT", f, "RIGHT", 0, 0)
    r.select = Kit.Select(f, SELECT_W)
    r.select.frame:SetPoint("RIGHT", r.link.frame, "LEFT", -GAP, 0)
    -- the text that stands in the place of the choice sits where the text of the choice would be (anchored to the link: a
    -- hidden frame is no reliable anchor)
    r.fixed = Kit.Text(f, "body", "small", "muted")
    r.fixed:SetPoint("LEFT", r.link.frame, "LEFT", 10 - GAP - SELECT_W, 0)
    r.fixed:SetWidth(SELECT_W - 20)
    r.fixed:SetWordWrap(false)
    -- a label without a check mark stands where the label of a check mark does
    r.label = Kit.Text(f, "strong", "label", "text")
    r.label:SetPoint("LEFT", f, "LEFT", Controls.PAD + Controls.CHECK + Controls.CHECK_GAP, 0)
    r.label:SetPoint("RIGHT", r.select.frame, "LEFT", -GAP, 0)
    r.label:SetWordWrap(false)
    return r
end

-- The page ---------------------------------------------------------------------------------------------------------------------

local function build(content)
    local page = Kit.Page("hud", content)
    local child = page.scroll.child
    local S = {}
    local top = Kit.TextLayer(child)
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(top) end)
    local rows = Kit.Pool(function() return newRow(child) end)
    local main = Kit.Button(child)
    local density = Kit.Density(child, page, top)

    local function header(text)
        local h = headers:Next()
        h:Set(text)
        page.flow:Row(h.frame, 38)
    end

    local function note(text, key)
        local n = notes:Next()
        local height = n:Set(text, key, page.flow.inner)
        page.flow:Row(n.frame, height + 4)
    end

    -- the message after "Take over my main abilities", the sentences of the editor of the spell lists
    local function message(added, skipped, present)
        local CD = ns.CD
        if added == nil then
            return L("Für deine Klasse gibt es keine Vorlage.", "There is no template for your class."), "danger"
        elseif added == false then
            return L("Die Liste konnte nicht gespeichert werden.", "The list could not be saved."), "danger"
        elseif added > 0 and skipped > 0 then
            return string.format(L("Aus der Vorlage hinzugefügt: %d. Weitere passen nicht mehr in die Liste (höchstens %d).",
                "Added from the template: %d. More do not fit in the list (at most %d)."), added, CD.MAX_SPELLS), "muted"
        elseif added > 0 then
            return string.format(L("Aus der Vorlage hinzugefügt: %d.", "Added from the template: %d."), added), "success"
        elseif skipped > 0 then
            return string.format(L("Die Liste ist voll (höchstens %d). Weitere Zauber der Vorlage passen nicht mehr.",
                "The list is full (at most %d). More spells of the template do not fit."), CD.MAX_SPELLS), "muted"
        elseif present > 0 then
            return L("Die Liste enthält die Zauber der Vorlage schon.", "The list already holds the spells of the template."), "muted"
        end
        return L("Dein Charakter kennt keinen Zauber dieser Vorlage. Die Liste bleibt unverändert.",
            "Your character does not know any spell of this template. The list stays unchanged."), "danger"
    end

    page.build = function(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        rows:Reset()

        header(L("Dichte", "Density"))
        density:Layout(flow)
        flow:Gap(12)

        header(L("Bausteine", "Elements"))
        local specs = rowSpecs()
        local shown = 0
        for i = 1, #specs do
            if pageOf(specs[i]) then
                local row = rows:Next()
                row:Set(specs[i])
                flow:Row(row.frame, ROW_H)
                shown = shown + 1
            end
        end
        if shown == 0 then
            note(L("Keine Bausteine vorhanden.", "No elements available."), "muted")
        end
        flow:Gap(10)

        local CD = ns.CD
        main.frame:SetShown(CD ~= nil and type(CD.SetupMain) == "function")
        if main.frame:IsShown() then
            main:Configure({ label = L("Meine wichtigsten Fähigkeiten übernehmen", "Take over my main abilities"),
                run = function()
                    local added, skipped, present = CD.SetupMain()
                    S.message = added ~= "blizzard" and { message(added, skipped, present) } or nil
                    p:Refresh()
                end })
            flow:Row(main.frame, Kit.BUTTON_H)
            flow:Gap(6)
            if type(CD.Source) == "function" and CD.Source(1) ~= "own" then
                note(string.format(L("Schaltet Gruppe 1 ein. Sie zeigt Blizzards Liste %s.",
                    "Turns on group 1. It shows Blizzard's %s list."), CD.BlizzardListName(CD.Source(1))), "muted")
            else
                note(L("Füllt Gruppe 1 mit den Fähigkeiten deiner Klasse, die eine längere Abklingzeit haben.",
                    "Fills group 1 with the abilities of your class that have a longer cooldown."), "muted")
            end
            if S.message then
                flow:Gap(6)
                note(S.message[1], S.message[2])
            end
        end
    end

    local function onSetting(path)
        if Kit.batching then
            return
        end
        if type(path) ~= "string" or string.sub(path, 1, 8) == "modules." then
            page:Refresh()
        end
    end

    page.onShow = function(p)
        S.message = nil
        local function refresh()
            if not Kit.batching then
                p:Refresh()
            end
        end
        p:Listen({ "ZUI_PROFILE_CHANGED", "ZUI_ADJUST_CHANGED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }, refresh)
        p:Listen({ "ZUI_SETTING_CHANGED" }, onSetting)
    end
    page.ui = { headers = headers, notes = notes, rows = rows, main = main, density = density, state = S }
    return page
end

Config.RegisterCustomPage("hud", build, { static = true })
