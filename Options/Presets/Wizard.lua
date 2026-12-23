local ADDON, ns = ...

local C, E, D, DB, L, Presets = ns.C, ns.E, ns.D, ns.DB, ns.L, ns.Presets
local Kit = ns.Config.Kit

-- The setup wizard: window, header with the step indicator, footer, navigation and the final apply. The steps register
-- themselves with Setup.RegisterStep (WizardSteps.lua: style and density, role and play, done; further files add more).
-- Nothing is created before the first Begin; until "Fertig" no setting or layout is written and nothing of the Blizzard
-- interface is replaced.

local Setup = { choice = nil, step = 1 }
ns.Setup = Setup

local WIDTH, HEIGHT, HEADER_H, FOOTER_H, PAD = 860, 668, 64, 60, 24
Setup.WIDTH, Setup.HEIGHT = WIDTH, HEIGHT

local ui -- the frames, nil before the first Begin

-- Steps -----------------------------------------------------------------------------------------------------------

local registry = {} -- the step definitions, sorted by `order` (stable: equal orders keep the registration order)

-- def: id (unique), order (number), title (text or function returning it), build(parent) -> { frame, Refresh, extra? },
-- visible(choice) -> bool (optional, default visible).
function Setup.RegisterStep(def)
    assert(type(def) == "table" and type(def.id) == "string", "step needs an id")
    assert(type(def.build) == "function", "step needs a build function: " .. def.id)
    assert(type(def.order) == "number", "step needs an order: " .. def.id)
    for _, r in ipairs(registry) do
        assert(r.id ~= def.id, "step registered twice: " .. def.id)
    end
    local at = #registry + 1
    for i, r in ipairs(registry) do
        if r.order > def.order then
            at = i
            break
        end
    end
    table.insert(registry, at, def)
    return def
end

-- The definitions of the visible steps, in order.
function Setup.VisibleSteps()
    local out = {}
    for _, def in ipairs(registry) do
        if def.visible == nil or def.visible(Setup.choice) then
            out[#out + 1] = def
        end
    end
    return out
end

-- Counts without building a list: the combat note asks on every PLAYER_REGEN event.
function Setup.StepCount()
    local n = 0
    for _, def in ipairs(registry) do
        if def.visible == nil or def.visible(Setup.choice) then
            n = n + 1
        end
    end
    return n
end

function Setup.StepId(n)
    local def = Setup.VisibleSteps()[n]
    return def and def.id
end

local function titleOf(def)
    return type(def.title) == "function" and def.title() or def.title
end

function Setup.StepTitles()
    local out = {}
    for i, def in ipairs(Setup.VisibleSteps()) do
        out[i] = titleOf(def)
    end
    return out
end

-- The built step (its { frame, Refresh }) or nil before its first visit.
function Setup.Object(id)
    return ui and ui.objects[id]
end

function Setup.IsLast()
    return Setup.onStart ~= true and Setup.step >= Setup.StepCount()
end

local function laterHint()
    ns.Print(L("Der Einrichtungsassistent bleibt zu. Starte ihn mit /zui setup oder auf der Startseite.",
        "The setup assistant stays closed. Start it with /zui setup or from the start page."))
end

-- Choice ---------------------------------------------------------------------------------------------------------

-- True when the active profile already holds saved changes (a new profile is then the safer target).
function Setup.ProfileHasChanges()
    local saved = ZenialUIDB and ZenialUIDB.profiles and ZenialUIDB.profiles[DB.profileName]
    return type(saved) == "table" and next(saved) ~= nil
end

-- What the summary compares against (the values of the suggestion): the size, the choices of the screen and module steps.
local BASE_FIELDS = { "sizeStep", "hudAspect", "perfProfile", "smart", "modules", "visualDesign", "visualDesignKeep" }

-- Lowers the size step until the layout of the choice is valid at the screen.
function Setup.Fit()
    local c = Setup.choice
    while c.sizeStep > 1 and not Presets.CheckChoice(c) do
        c.sizeStep = c.sizeStep - 1
    end
end

-- The fields whose deliberate change the choice remembers (choice.picked): the start values of "KennoBes Einstellungen"
-- (Presets.OwnerStart) never replace them. For the modules each switch the player turned is remembered on its own.
local PICKED = { visualDesign = true, density = true, smart = true, style = true }

-- A step changes only the pending choice, never the database.
function Setup.Choose(field, value)
    local c = Setup.choice
    if not c then
        return
    end
    c.picked = c.picked or {}
    if field == "modules" then
        local before = c.modules or {}
        local picked = c.picked.modules or {}
        for id, v in pairs(value or {}) do
            if before[id] ~= v then
                picked[id] = true
            end
        end
        c.picked.modules = picked
    elseif PICKED[field] then
        c.picked[field] = true
    end
    c[field] = value
    if field == "visualDesign" then
        c.visualDesignKeep = nil -- a chosen design replaces an unknown saved one
    end
    if field == "target" then
        Setup.targetChosen = true -- a deliberate choice: "Take the suggestion" keeps it
    end
    if field == "mode" then
        Setup.previewMode = value
    end
    if field == "style" or field == "role" or field == "hudAspect" or field == "density" then
        Setup.Fit()
    end
    Setup.Refresh()
end

-- "KennoBes Einstellungen" (Owner.lua) on or off for the pending choice: its start values (the design "Modern" and its module
-- switches) replace what the player did not pick on purpose; off, those return to the suggestion (Presets.OwnerStart). The
-- other steps show them as their preselection. The values are written only with "Fertig", like everything else.
function Setup.SetOwner(on)
    local c = Setup.choice
    on = on == true
    if not c or (c.owner == true) == on then
        return
    end
    Presets.OwnerStart(c, on, Setup.base)
    Setup.Refresh()
end

-- The situation the miniature of step 1 shows; it only changes the view.
function Setup.SetPreviewMode(mode)
    Setup.previewMode = mode
    Setup.Refresh()
end

-- Opens or folds "More options". Only the view changes: what was chosen inside stays in the draft, folded or not.
function Setup.SetMore(open)
    local c = Setup.choice
    open = open == true
    if not c or (Setup.moreOpen == true) == open then
        return
    end
    Setup.moreOpen = open
    Setup.Refresh()
end

-- A fresh pending choice: the suggestion, "More options" folded, the miniature on the detected situation. A profile
-- that already holds changes preselects the new profile; `keepTarget` carries a deliberate choice of the target over.
local function newChoice(keepTarget, owner)
    local c = Presets.Suggest()
    if Setup.ProfileHasChanges() then
        c.target = "newProfile" -- the safer target, preselected in the summary
    end
    if keepTarget then
        c.target = keepTarget
    end
    Setup.targetChosen = keepTarget ~= nil
    Setup.choice = c
    Setup.base = {}
    for _, field in ipairs(BASE_FIELDS) do
        Setup.base[field] = c[field]
    end
    Setup.moreOpen, Setup.previewMode = false, c.mode
    if owner then
        Presets.OwnerStart(c, true, Setup.base)
    end
end

-- Window ------------------------------------------------------------------------------------------------------------

local function build()
    local frame = CreateFrame("Frame", "ZenialUISetup", ns.Root)
    frame:SetSize(WIDTH, HEIGHT)
    frame:SetPoint("CENTER", ns.Root, "CENTER", 0, 0)
    frame:SetFrameStrata("DIALOG")
    frame:SetToplevel(true)
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:EnableKeyboard(true)
    frame:Hide()
    D.panel(frame, { surface = "bg", alpha = 1 })
    ui = { frame = frame, containers = {}, objects = {}, pills = {}, buttons = {} }

    local header = CreateFrame("Frame", nil, frame)
    header:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    header:SetHeight(HEADER_H)
    header:EnableMouse(true)
    header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart", function()
        frame:StartMoving()
    end)
    header:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
    end)
    local mark = header:CreateTexture(nil, "OVERLAY")
    mark:SetTexture(D.tex.Brand)
    mark:SetSize(28, 28)
    mark:SetPoint("TOPLEFT", header, "TOPLEFT", PAD, -16)
    local brand = Kit.Text(header, "strong", "title", "text")
    brand:SetPoint("TOPLEFT", header, "TOPLEFT", PAD + 38, -12)
    brand:SetText("ZENIAL UI")
    ui.sub = Kit.Text(header, "body", "small", "muted")
    ui.sub:SetPoint("TOPLEFT", header, "TOPLEFT", PAD + 38, -34)
    ui.sub:SetText(L("Einrichtung", "Setup"))
    ui.stepText = Kit.Text(header, "body", "small", "muted", "RIGHT")
    ui.stepText:SetPoint("TOPRIGHT", header, "TOPRIGHT", -PAD, -14)
    ui.profile = Kit.Text(header, "body", "small", "muted", "RIGHT")
    ui.profile:SetPoint("TOPRIGHT", header, "TOPRIGHT", -PAD, -46)
    ui.profile:SetPoint("TOPLEFT", header, "TOPLEFT", PAD + 300, -46)
    ui.profile:SetWordWrap(false)
    ui.header = header
    local line = D.line(frame)
    line:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -HEADER_H)
    line:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -HEADER_H)

    local footer = CreateFrame("Frame", nil, frame)
    footer:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    footer:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    footer:SetHeight(FOOTER_H)
    local fline = D.line(frame)
    fline:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, FOOTER_H)
    fline:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, FOOTER_H)
    ui.note = Kit.Text(footer, "body", "small", "warning")
    ui.note:SetPoint("LEFT", footer, "LEFT", PAD + 200, 0)
    ui.note:SetPoint("RIGHT", footer, "RIGHT", -PAD - 260, 0)
    ui.note:SetText("")
    local b = ui.buttons
    b.back = Kit.Button(footer)
    b.take = Kit.Button(footer)
    b.later = Kit.Button(footer)
    b.next = Kit.Button(footer)
    b.back.frame:SetPoint("LEFT", footer, "LEFT", PAD, 0)
    b.take.frame:SetPoint("LEFT", footer, "LEFT", PAD, 0)
    b.next.frame:SetPoint("RIGHT", footer, "RIGHT", -PAD, 0)
    b.later.frame:SetPoint("RIGHT", b.next.frame, "LEFT", -10, 0)

    frame:SetScript("OnKeyDown", function(self, key)
        local handled = false
        if key == "ESCAPE" then
            -- another window that closes on Escape (the settings) goes first; the next Escape reaches the wizard
            if not Setup.OtherSpecialFrame() then
                handled = true
                Setup.Later()
            end
        elseif key == "ENTER" or key == "NUMPADENTER" then
            handled = true
            Setup.Next()
        end
        if self.SetPropagateKeyboardInput then
            C.call(self.SetPropagateKeyboardInput, self, not handled)
        end
    end)
    frame:SetScript("OnHide", function()
        E.OffAll("setup")
    end)
end

function Setup.OtherSpecialFrame()
    for i = 1, #UISpecialFrames do
        local other = _G[UISpecialFrames[i]]
        if other and other ~= (ui and ui.frame) and other.IsShown and other:IsShown() then
            return true
        end
    end
    return false
end

-- The line under the step title: which profile the setup works on and who uses it, or which profile it creates.
function Setup.ProfileLine(c)
    local name = DB.profileName
    if c and c.target == "newProfile" then
        return string.format(L("Neues Profil „%s“", "New profile “%s”"),
            Presets.NewProfileName(c.style, c.visualDesign))
    end
    return string.format(L("Profil „%s“ · genutzt von %d Charakter(en)", "Profile “%s” · used by %d character(s)"),
        name, DB.UsedBy(name))
end

-- Shows the container of the current step, building it on first use, and updates header and footer.
function Setup.Refresh()
    if not ui or not Setup.choice then
        return
    end
    local start = Setup.onStart == true
    local defs = Setup.VisibleSteps()
    local count = #defs
    Setup.step = math.max(1, math.min(count, Setup.step))
    local pos = Setup.step
    local id = start and "start" or defs[pos].id
    if start then
        ui.stepText:SetText(L("Einrichtung", "Setup"))
        ui.sub:SetText(L("Einrichtung", "Setup"))
    else
        ui.stepText:SetText(titleOf(defs[pos]))
        ui.sub:SetText(string.format(L("Einrichtung · Schritt %d von %d", "Setup · step %d of %d"), pos, count))
    end
    -- the strip: one pill per visible step, anchored from the right so the last one stays at the same place
    for i = 1, math.max(count, #ui.pills) do
        local pill = ui.pills[i]
        if not pill and i <= count then
            pill = ui.header:CreateTexture(nil, "ARTWORK")
            pill:SetSize(52, 4)
            ui.pills[i] = pill
        end
        if pill then
            pill:SetShown(i <= count)
            if i <= count then
                pill:ClearAllPoints()
                pill:SetPoint("TOPRIGHT", ui.header, "TOPRIGHT", -PAD - (count - i) * 58, -38)
                local r, g, b = D.color(not start and i <= pos and "accent" or "lineStrong")
                pill:SetColorTexture(r, g, b, 1)
            end
        end
    end
    for key, container in pairs(ui.containers) do
        container:SetShown(key == id)
    end
    if not ui.containers[id] then
        local container = CreateFrame("Frame", nil, ui.frame)
        container:SetPoint("TOPLEFT", ui.frame, "TOPLEFT", PAD, -(HEADER_H + 12))
        container:SetPoint("BOTTOMRIGHT", ui.frame, "BOTTOMRIGHT", -PAD, FOOTER_H + 8)
        ui.containers[id] = container
        ui.objects[id] = (start and Setup.StartPage or defs[pos].build)(container)
    end
    ui.containers[id]:Show()
    ui.profile:SetText(start and "" or Setup.ProfileLine(Setup.choice))
    local arrived = ui.shownId ~= id -- the step is shown again (not only refreshed): it may start from its top
    ui.shownId = id
    if arrived and ui.objects[id].OnShow then
        ui.objects[id]:OnShow()
    end
    ui.objects[id]:Refresh()
    ui.frame:SetHeight(HEIGHT + (ui.objects[id].extra or 0))
    local b = ui.buttons
    -- all of them are labelled on every refresh: a label set only once while the window was built at login stayed
    -- empty in the client, the one set here did not
    b.back:Configure({ label = L("Zurück", "Back"), run = function()
        Setup.Back()
    end })
    b.take:Configure({ label = L("Vorschlag übernehmen", "Take the suggestion"), run = function()
        Setup.TakeSuggestion()
    end })
    b.later:Configure({ label = L("Später", "Later"), run = function()
        Setup.Later()
    end })
    b.back.frame:SetShown(not start and pos > 1)
    b.take.frame:SetShown(not start and pos == 1)
    if start then
        -- the first profile row is the primary action here
        b.next:Configure({ label = L("Neu einrichten", "Set up new"), run = function()
            Setup.Go(1)
        end })
    else
        b.next:Configure({ label = pos == count and L("Fertig", "Finish") or L("Weiter", "Next"), primary = true, run = function()
            Setup.Next()
        end })
    end
    Setup.RefreshNote()
end

-- The combat note of the last step; follows PLAYER_REGEN_DISABLED / PLAYER_REGEN_ENABLED while the window is open.
function Setup.RefreshNote()
    if not ui then
        return
    end
    ui.note:SetText(Setup.IsLast() and C.inCombat() and L("Du bist im Kampf: Die Oberfläche wird nach dem Kampf aktiviert.",
        "You are in combat: the interface is activated after combat.") or "")
end

function Setup.Go(n)
    Setup.onStart = false
    Setup.step = math.max(1, math.min(Setup.StepCount(), n))
    Setup.Refresh()
end

function Setup.Back()
    if Setup.step > 1 then
        Setup.Go(Setup.step - 1)
    end
end

function Setup.Next()
    if Setup.onStart then
        return -- Enter must not start a profile by accident
    end
    if Setup.step < Setup.StepCount() then
        Setup.Go(Setup.step + 1)
    else
        Setup.Finish()
    end
end

-- Public API -----------------------------------------------------------------------------------------------------------

function Setup.IsOpen()
    return ui ~= nil and ui.frame:IsShown() == true
end

function Setup.Close()
    if ui and ui.frame:IsShown() then
        ui.frame:Hide()
    end
end

function Setup.Begin()
    if not ui then
        build()
    end
    if not Setup.choice then
        newChoice()
    end
    Setup.step = 1
    -- a character that is not set up offers the profiles of the characters that are
    Setup.onStart = DB.Char().setupDone ~= true and #DB.SetUpProfiles() > 0
    ui.shownId = nil
    ui.frame:Show()
    E.On("PLAYER_REGEN_DISABLED", Setup.RefreshNote, "setup")
    E.On("PLAYER_REGEN_ENABLED", Setup.RefreshNote, "setup")
    E.On("ZUI_SETUP_DONE", Setup.Started, "setup")
    Setup.Refresh()
    return true
end

-- The interface was activated another way (/zui start, the dashboard): nothing is left to set up here.
function Setup.Started()
    Setup.choice = nil
    Setup.Close()
end

-- "Später": the Blizzard interface stays, nothing is written.
function Setup.Later()
    Setup.choice = nil
    Setup.Close()
    laterHint()
end

-- Applies the choice, marks the setup done and starts the modules (they wait for the end of combat themselves).
function Setup.Finish()
    local choice = Setup.choice
    if not choice then
        return false
    end
    local report = Presets.Apply(choice)
    if not report.ok then
        Setup.report = report
        ns.Print(L("Die Einrichtung konnte nicht angewendet werden.", "The setup could not be applied."))
        if report.error == "layoutlimit" then
            ns.Print(L("Es sind höchstens 50 Layouts möglich. Lösche auf der Seite „Layouts“ nicht benötigte Layouts.",
                "At most 50 layouts are possible. Delete layouts you do not need on the Layouts page."))
        end
        if report.rolledBack == false then
            -- the way back did not complete: say where the player stands now (the data for a recovery is in the report)
            ns.Print(string.format(L("Nicht alles ließ sich zurücksetzen. Aktives Profil: „%s“.",
                "Not everything could be put back. Active profile: “%s”."), tostring(DB.profileName)))
            for _, left in ipairs(report.recovery and report.recovery.leftovers or {}) do
                if left.kind == "profile" then
                    ns.Print(string.format(L("Übrig ist das Profil „%s“. Du kannst es auf der Seite „Profile“ löschen.",
                        "The profile “%s” is left. You can delete it on the Profiles page."), left.name))
                elseif left.kind == "layout" then
                    ns.Print(string.format(L("Übrig ist das Layout „%s“.", "The layout “%s” is left."), left.name))
                end
            end
        else
            -- the plan refuses before the first write, or the failed apply was put back completely
            ns.Print(L("Es wurde nichts geändert.", "Nothing was changed."))
        end
        return false
    end
    local combat = C.inCombat()
    DB.Char().setupDone = true
    -- every module follows its switch: the switched-on ones start, running modules whose switch is off (also one the
    -- player turned off earlier) are switched off like on the dashboard. EnableAll goes first: in combat both wait for
    -- its end under the same key, and the last request wins.
    ns.Modules.EnableAll()
    for _, m in ipairs(ns.Modules.List()) do
        if m.active and DB.Get("modules." .. m.id .. ".enabled") == false then
            ns.Modules.SetEnabled(m.id, false)
        end
    end
    Setup.report = report
    Setup.choice = nil
    Setup.Close()
    ns.Print(L("Fertig. Mit /zui öffnest du die Einstellungen. Den Layout-Editor findest du unter „Layouts“.",
        "Done. Type /zui for the settings. The layout editor is on the “Layouts” page."))
    if #report.modulesOff > 0 then
        ns.Print(L("Ausgeschaltete Module schaltest du oben neben dem Namen auf ihrer Seite ein.",
            "You can switch the modules that are off on their page, next to the name."))
    end
    if report.verified == false then
        ns.Print(string.format(L("%d Einstellungen haben nicht den geplanten Wert.", "%d settings do not have the planned value."),
            #report.mismatches))
    end
    if combat then
        Setup.CombatHint()
    end
    return true
end

function Setup.CombatHint()
    ns.Print(L("Du bist im Kampf: Die Oberfläche wird nach dem Kampf aktiviert.",
        "You are in combat: the interface is activated after combat."))
end

-- "Vorschlag übernehmen": the suggested values, straight to the last step (nothing is written before "Fertig"). A target
-- the player chose deliberately stays.
function Setup.TakeSuggestion()
    if not Setup.choice then
        return false
    end
    newChoice(Setup.targetChosen and Setup.choice.target or nil, Setup.choice.owner == true)
    Setup.Go(Setup.StepCount())
    return true
end

function Setup.Frame()
    return ui and ui.frame
end

function Setup.UI()
    return ui
end

ns.Slash.Register("setup", function()
    Setup.Begin()
end, "Einrichtungsassistent öffnen", "Open the setup assistant")
