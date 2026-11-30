local ADDON, ns = ...

local D, E, L, Config, Schema, Controls = ns.D, ns.E, ns.L, ns.Config, ns.Schema, ns.Controls
local Kit = Config.Kit
local PF = ns.ProcFx

-- The settings page of the proc effects: the size and the distance, then every proc the class can track with a theme, a place
-- and (for procs that stack) the switch for full stacks. The list is read from the client, so it is there and editable while
-- the module is off. The module switch sits in the page header next to the title.

Schema.Page({ id = "procfx", order = 170, icon = "cooldowns", module = "procfx",
    title = L("Proc-Effekte", "Proc effects"),
    desc = L("Leuchtbögen um die Figur, solange ein Proc aktiv ist.", "Arcs of light around the figure while a proc is active.") })

local ICON = 28
local LINE_H = 30
local SELECT_THEME_W, SELECT_PLACE_W = 130, 160
local NONE = "none"

local function themes()
    return {
        { NONE, "—" },
        { "thunder", L("Donner", "Thunder") },
        { "earth", L("Erde", "Earth") },
        { "water", L("Wasser", "Water") },
        { "arcane", L("Arkan", "Arcane") },
        { "fire", L("Feuer", "Fire") },
        { "frost", L("Frost", "Frost") },
        { "neutral", L("Neutral", "Neutral") },
    }
end

local function places()
    return {
        { NONE, "—" },
        { "left", L("Links", "Left") },
        { "right", L("Rechts", "Right") },
        { "top", L("Oben", "Top") },
        { "bottom", L("Unten", "Bottom") },
        { "sides", L("Links und rechts", "Left and right") },
        { "topbottom", L("Oben und unten", "Top and bottom") },
    }
end

local function sizes()
    return {
        { 1, L("Klein", "Small") },
        { 2, L("Mittel", "Medium") },
        { 3, L("Groß", "Large") },
    }
end

local function hintOf(status)
    if status == "full" then
        return L("Platz voll", "No room left")
    elseif status == "limit" then
        return L("Höchstzahl erreicht", "Maximum reached")
    end
    return ""
end

local function build(content)
    local page = Kit.Page("procfx", content)
    local child = page.scroll.child
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(child) end)
    local generals = {}

    -- A settings row of the schema pages bound to a module setting (size, distance), made once.
    local function general(key, kind, def)
        local c = generals[key]
        if not c then
            c = Controls.Acquire(kind, child)
            generals[key] = c
        end
        -- bound once: a new Bind would end a drag of the slider, afterwards only the control is refreshed
        if not c.def then
            def.type, def.path = kind, "modules.procfx." .. key
            c:Bind(def)
        else
            c:Refresh()
        end
        c.frame:Show()
        c.frame.zuiFlat = c.height
        page.flow:Row(c.frame, c.height)
    end

    local rows = Kit.Pool(function()
        local f = CreateFrame("Frame", nil, child)
        local item = { frame = f }
        item.icon = f:CreateTexture(nil, "ARTWORK")
        item.icon:SetSize(ICON, ICON)
        item.icon:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -4)
        item.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        item.name = Kit.Text(f, "strong", "label", "text")
        item.name:SetPoint("LEFT", item.icon, "RIGHT", 8, 0)
        item.name:SetWordWrap(false)
        item.hint = Kit.Text(f, "body", "small", "muted", "RIGHT")
        item.hint:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -10)
        item.name:SetPoint("RIGHT", item.hint, "LEFT", -8, 0)
        item.themeLabel = Kit.Text(f, "body", "small", "muted")
        item.themeLabel:SetText(L("Thema", "Theme"))
        item.placeLabel = Kit.Text(f, "body", "small", "muted")
        item.placeLabel:SetText(L("Platz", "Place"))
        item.theme = Kit.Select(f, SELECT_THEME_W)
        item.place = Kit.Select(f, SELECT_PLACE_W)
        item.themeLabel:SetPoint("TOPLEFT", f, "TOPLEFT", ICON + 12, -LINE_H - 12)
        item.theme.frame:SetPoint("TOPLEFT", f, "TOPLEFT", ICON + 56, -LINE_H - 4)
        item.placeLabel:SetPoint("LEFT", item.theme.frame, "RIGHT", 16, 0)
        item.place.frame:SetPoint("LEFT", item.placeLabel, "RIGHT", 8, 0)
        item.full = Kit.Switch(f)
        item.full.frame:SetPoint("TOPLEFT", f, "TOPLEFT", ICON + 56, -2 * LINE_H - 8)
        item.fullLabel = Kit.Text(f, "body", "body", "text")
        item.fullLabel:SetPoint("LEFT", item.full.frame, "RIGHT", 8, 0)
        item.fullLabel:SetText(L("Nur bei vollen Stapeln", "Only at full stacks"))
        return item
    end)

    local function header(text)
        local h = headers:Next()
        h:Set(text)
        page.flow:Row(h.frame, Kit.HEADER_H)
    end

    local function note(text, key)
        local n = notes:Next()
        local height = n:Set(text, key, page.flow.inner)
        page.flow:Row(n.frame, height + 4)
    end

    local function fillRow(item, cand, status)
        local entry = PF.Get(cand.id)
        item.id = cand.id
        item.icon:SetTexture(cand.icon)
        item.name:SetText(cand.name)
        item.hint:SetText(hintOf(status))
        local stacks = type(cand.stacks) == "number" and cand.stacks > 1
        item.theme:Configure({ values = themes(), current = entry.theme or NONE, onPick = function(value)
            PF.Set(cand.id, "theme", value ~= NONE and value or nil)
            page:Refresh()
        end })
        item.place:Configure({ values = places(), current = entry.place or NONE, onPick = function(value)
            PF.Set(cand.id, "place", value ~= NONE and value or nil)
            page:Refresh()
        end })
        item.full.frame:SetShown(stacks)
        item.fullLabel:SetShown(stacks)
        if stacks then
            item.full:Configure({ on = entry.full, onChange = function(value)
                PF.Set(cand.id, "full", value)
                page:Refresh()
            end })
        end
        item.frame.zuiH = stacks and 3 * LINE_H + 8 or 2 * LINE_H + 12
    end

    page.build = function(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        rows:Reset()

        header(L("Allgemein", "General"))
        general("size", "select", { label = L("Größe", "Size"), values = sizes() })
        general("distance", "slider", { label = L("Abstand zur Figur", "Distance to the figure"), min = 50, max = 300, step = 5 })
        p.pendingShown = PF.pending == true
        if PF.pending then
            note(L("Wird nach dem Kampf übernommen", "Applied after combat"), "muted")
        end
        flow:Gap(10)

        header(L("Procs", "Procs"))
        local list = PF.Candidates()
        if #list == 0 and PF.Locked() then
            note(L("Die Liste wird nach dem Kampf geladen.", "The list is loaded after combat."), "muted")
        elseif #list == 0 then
            note(L("Blizzards Abklingzeit-Manager verfolgt für deine Klasse keine Procs.",
                "Blizzard's cooldown manager tracks no procs for your class."), "muted")
        end
        for i = 1, #list do
            local item = rows:Next()
            fillRow(item, list[i], PF.Status(list[i].id))
            flow:Row(item.frame, item.frame.zuiH)
            flow:Gap(4)
        end
    end

    -- The plan behind the hints is kept until something changes; the page asks for a fresh one when it opens and when the
    -- viewer or the combat state changes.
    page.onShow = function(p)
        PF.Invalidate()
        local function later()
            E.NextFrame("zui_procfx_page", function()
                if p.shown then
                    PF.Invalidate()
                    p:Refresh()
                end
            end)
        end
        p:Listen({ "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "COOLDOWN_VIEWER_DATA_LOADED", "SPELLS_CHANGED",
            "ADDON_RESTRICTION_STATE_CHANGED", "ZUI_PROFILE_CHANGED" }, later)
        p:Listen({ "ZUI_SETTING_CHANGED" }, function(path)
            if type(path) ~= "string" or path:sub(1, 14) ~= "modules.procfx" then
                return
            end
            -- a drag of size or distance must not be rebuilt: only the controls follow (unless the note of the page changes)
            if (path == "modules.procfx.size" or path == "modules.procfx.distance") and p.pendingShown == (PF.pending == true) then
                for _, c in pairs(generals) do
                    if c.def then
                        c:Refresh()
                    end
                end
                return
            end
            later()
        end)
    end

    page.ui = { rows = rows, notes = notes, headers = headers, generals = generals }
    return page
end

Config.RegisterCustomPage("procfx", build, { static = true })
