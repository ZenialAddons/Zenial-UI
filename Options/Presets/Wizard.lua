local ADDON, ns = ...

local C, E, D, DB, L, Presets = ns.C, ns.E, ns.D, ns.DB, ns.L, ns.Presets
local Kit = ns.Config.Kit

-- The setup wizard: window, header with the step indicator, footer, navigation and the final apply. The steps register
-- themselves with Setup.RegisterStep (WizardSteps.lua: the design, the arrangement, the check; further files add more). The
-- way through it:
--   1. "Design": the large preview of the middle of the screen (WizardStage.lua) with the real frames of the plan, the tiles of
--      the designs (each with its player frame) and, for a class with more than one role, the role. Everything else has a
--      default. "Fertig" applies from here; "Anpassen" opens the steps of the details (Setup.detail).
--   2. (details) "Anordnung" (the templates on the whole screen, the own layout for healers, KennoBes Einstellungen),
--      "Anzeige und Bildschirm" and "Module".
--   3. (details) "Prüfen und fertig": target profile, what changes, what is created, and "Fertig".
-- The situation and the role the preview shows (Setup.view) are only the example: they never change the choice. Nothing is
-- created before the first Begin; until "Fertig" no setting or layout is written and nothing of the Blizzard interface is
-- replaced. Every step reads the same plan (Setup.Plan(), Presets.Plan of the pending choice, made once per refresh).

local Setup = { choice = nil, step = 1, detail = false }
ns.Setup = Setup

local WIDTH, HEIGHT, HEADER_H, FOOTER_H, PAD = 1440, 860, 64, 60, 24
Setup.WIDTH, Setup.HEIGHT, Setup.PAD = WIDTH, HEIGHT, PAD
Setup.CONTENT_W, Setup.CONTENT_H = WIDTH - 2 * PAD, HEIGHT - HEADER_H - 12 - FOOTER_H - 8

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

-- True on a step with "Fertig": the first one and the last one.
function Setup.CanFinish()
    return Setup.onStart ~= true and (Setup.step == 1 or Setup.step >= Setup.StepCount())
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

-- What the summary compares against (the values of the suggestion): the size, the choices of the screen and module steps;
-- "KennoBes Einstellungen" switched off returns to them (Presets.OwnerStart).
local BASE_FIELDS = { "sizeStep", "hudAspect", "perfProfile", "density", "smart", "modules", "visualDesign",
    "visualDesignKeep" }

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

-- The plan of the pending choice (Presets.Plan), made once per refresh; every step, the preview and "Fertig" read it.
function Setup.Plan()
    local c = Setup.choice
    if not c then
        return nil
    end
    if Setup.planFor ~= c or not Setup.plan then
        Setup.plan, Setup.planFor = Presets.Plan(c), c
    end
    return Setup.plan
end

local function dropPlan()
    Setup.plan, Setup.planFor = nil, nil
end

-- The example the preview shows: a situation of VIEW_SITUATIONS and a role. Only the view; the choice stays as it is.
Setup.VIEW_SITUATIONS = { "solo", "party", "dungeon", "raid25", "raid40", "pvp" }
local VIEW_GEO = { solo = { "solo", 1 }, party = { "party", 1 }, dungeon = { "dungeon", 1 }, raid25 = { "raid", 2 },
    raid40 = { "raid", 3 }, pvp = { "pvp", 1 } }
Setup.VIEW_GEO = VIEW_GEO

function Setup.SetView(field, value)
    Setup.view = Setup.view or {}
    if field == "situation" and VIEW_GEO[value] or field == "role" and Presets.isRole[value]
        or field == "zoom" and (value == "middle" or value == "screen") then
        Setup.view[field] = value
        Setup.Refresh()
    end
end

-- The situation of the game as a situation of the view (a raid shows 25 players).
local function viewSituation(current)
    if current == "raid" then
        return "raid25"
    end
    return VIEW_GEO[current] and current or "solo"
end

-- An own layout for healers, made only with "Fertig" (choice.exceptions, Presets.MakeException): on or off for the pending
-- choice.
function Setup.SetHealerLayout(on)
    local c = Setup.choice
    if not c then
        return
    end
    local ex = {}
    for role, v in pairs(c.exceptions or {}) do
        ex[role] = v
    end
    ex.HEALER = on == true or nil
    c.exceptions = next(ex) and ex or nil
    -- the example shows what was switched: the healer with the own layout, back to the own role when it is off
    Setup.view = Setup.view or {}
    Setup.view.role = on == true and "HEALER" or c.role
    Setup.Refresh()
end

-- The geometry of the plan for the view (Presets.Geometry): the template the plan writes (the variant of the role when it gets
-- an own layout), with the planned settings, the modules that end up off and Smart Layout of the choice. Reads only.
function Setup.Geometry(plan, view)
    local c = Setup.choice
    plan = plan or Setup.Plan()
    view = view or Setup.view or {}
    if not (c and plan and plan.ok) then
        return nil
    end
    local role = view.role or c.role
    local key = plan.key
    for _, e in ipairs(plan.exceptions or {}) do
        if e.role == role then
            key = e.base
        end
    end
    local settings = {}
    for _, op in ipairs(plan.ops or {}) do
        if op.kind == "set" then
            settings[op.path] = op.value
        end
    end
    for _, op in ipairs(plan.ops or {}) do
        if op.kind == "adjust" and op.role == role and op.value ~= nil then
            settings[op.path] = op.value
        end
    end
    local off = {}
    for id, value in pairs(plan.modules and plan.modules.values or {}) do
        if value == false then
            off[id] = false
        end
    end
    local g = VIEW_GEO[view.situation] or VIEW_GEO.solo
    return Presets.Geometry(key, { width = c.width, height = c.height, hudAspect = c.hudAspect, sizeStep = c.sizeStep,
        role = role, situation = g[1], bracket = g[2], base = plan.mode == "layout" and "profile" or "template",
        settings = settings, modules = off, smart = c.smart or false })
end

-- The one large preview of the wizard (WizardStage.lua), made on first use and moved into the step that shows it.
function Setup.Stage()
    if not Setup.stage then
        Setup.stage = ns.SetupStage.New(ui.frame, 100, 100)
    end
    return Setup.stage
end

-- Shows the preview of the plan in `parent` at x, y (from the top left) in a box of w x h: the view `view` (default
-- Setup.view), with `focus` the middle of the screen at up to the size of the game.
function Setup.ShowStage(parent, x, y, w, h, labels, view, focus)
    local stage = Setup.Stage()
    local frame = stage.frame
    if frame:GetParent() ~= parent then
        frame:SetParent(parent)
    end
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    stage:Resize(w, h)
    local geo = Setup.Geometry(nil, view)
    if geo then
        local plan = Setup.Plan()
        stage:Set(geo, { design = Setup.choice.visualDesign, labels = labels, smart = Setup.choice.smart,
            modules = plan.modules and plan.modules.values, focus = focus == true })
    else
        stage:Release()
    end
    return stage
end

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

-- "KennoBes Einstellungen" (Owner.lua) on or off for the pending choice: its start values (design, density, Smart Layout and
-- module switches) replace what the player did not pick on purpose; off, those return to the suggestion (Presets.OwnerStart).
-- The other steps show them as their preselection. The values are written only with "Fertig", like everything else.
function Setup.SetOwner(on)
    local c = Setup.choice
    on = on == true
    if not c or (c.owner == true) == on then
        return
    end
    Presets.OwnerStart(c, on, Setup.base)
    Setup.Fit() -- the density may change: never a size at which the layout is not valid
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

-- The design a fresh profile starts with: ZENIAL Signature. A profile that holds anything (a saved design, own values, a done
-- setup) keeps its design as the preselection.
Setup.FRESH_DESIGN = "v1.signature"

-- True for a profile nothing was done with yet: no saved value and no setup on this character.
function Setup.IsFreshProfile()
    return not Setup.ProfileHasChanges() and DB.Char().setupDone ~= true
end

-- A fresh pending choice: the suggestion, "More options" folded, the miniature on the detected situation. A profile
-- that already holds changes preselects the new profile; `keepTarget` carries a deliberate choice of the target over.
local function newChoice(keepTarget, owner)
    local c = Presets.Suggest()
    local VD = ns.VisualDesigns
    if Setup.IsFreshProfile() and VD and VD.IsKnown(Setup.FRESH_DESIGN) and not c.visualDesignKeep then
        c.visualDesign = Setup.FRESH_DESIGN
    end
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
    Setup.view = { situation = viewSituation(ns.Situation and ns.Situation.current), role = c.role }
    dropPlan()
    if owner then
        Presets.OwnerStart(c, true, Setup.base)
        Setup.Fit()
    end
end

-- Window ------------------------------------------------------------------------------------------------------------

-- The window never reaches past the screen: a small root (a large interface size) scales it down.
local function fitScale(frame)
    local root = ns.Root
    local rw, rh = root and root:GetWidth() or 0, root and root:GetHeight() or 0
    local scale = 1
    if rw > 0 and rh > 0 then
        scale = math.min(1, (rw - 24) / WIDTH, (rh - 24) / HEIGHT)
    end
    if frame:GetScale() ~= scale then
        frame:SetScale(scale)
    end
end
Setup.FitScale = fitScale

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
    -- the middle of the footer: the draft in one line (every step shows what is chosen) and the note of the combat
    ui.draft = Kit.Text(footer, "body", "small", "muted", "CENTER")
    ui.draft:SetPoint("LEFT", footer, "LEFT", PAD + 200, 8)
    ui.draft:SetPoint("RIGHT", footer, "RIGHT", -PAD - 300, 8)
    ui.draft:SetWordWrap(false)
    ui.draft:SetText("")
    ui.note = Kit.Text(footer, "body", "small", "warning", "CENTER")
    ui.note:SetPoint("LEFT", footer, "LEFT", PAD + 200, -10)
    ui.note:SetPoint("RIGHT", footer, "RIGHT", -PAD - 300, -10)
    ui.note:SetWordWrap(false)
    ui.note:SetText("")
    local b = ui.buttons
    b.back = Kit.Button(footer)
    b.custom = Kit.Button(footer)
    b.later = Kit.Button(footer)
    b.next = Kit.Button(footer)
    b.back.frame:SetPoint("LEFT", footer, "LEFT", PAD, 0)
    b.custom.frame:SetPoint("LEFT", footer, "LEFT", PAD, 0)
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
            -- on the start page and on the first step Enter does nothing: a profile is set up only with a click
            handled = true
            Setup.Enter()
        elseif (key == "LEFT" or key == "RIGHT") and not Setup.onStart and Setup.choice then
            -- the designs one by one on the first step, the templates on the step of the arrangement
            local id = Setup.StepId(Setup.step)
            if id == "style" then
                handled = true
                Setup.StepDesign(key == "LEFT" and -1 or 1)
            elseif id == "arrange" then
                handled = true
                Setup.StepStyle(key == "LEFT" and -1 or 1)
            end
        end
        if self.SetPropagateKeyboardInput then
            C.call(self.SetPropagateKeyboardInput, self, not handled)
        end
    end)
    frame:SetScript("OnHide", function()
        E.OffAll("setup")
        if Setup.stage then
            Setup.stage:Release()
        end
        local first = ui.objects.style
        if first and first.Release then
            first:Release()
        end
        if Setup.CloseDesignView then
            Setup.CloseDesignView()
        end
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
-- The end of a combat while the window is open: drawn again only when something was drawn during the combat (Setup.stale: the
-- preview stood with places instead of real frames, the profile list was locked); else only the combat note goes.
function Setup.AfterCombat()
    if Setup.stale then
        Setup.Refresh()
    else
        Setup.RefreshNote()
    end
end

function Setup.Refresh()
    if not ui or not Setup.choice then
        return
    end
    Setup.stale = C.inCombat() or nil
    dropPlan()
    fitScale(ui.frame)
    local start = Setup.onStart == true
    local defs = Setup.VisibleSteps()
    local count = #defs
    Setup.step = math.max(1, math.min(count, Setup.step))
    local pos = Setup.step
    local id = start and "start" or defs[pos].id
    -- one step only (the quick way): no count and no strip
    local single = count < 2
    if start then
        ui.stepText:SetText(L("Einrichtung", "Setup"))
        ui.sub:SetText(L("Einrichtung", "Setup"))
    else
        ui.stepText:SetText(single and "" or titleOf(defs[pos]))
        ui.sub:SetText(single and L("Einrichtung", "Setup")
            or string.format(L("Einrichtung · Schritt %d von %d", "Setup · step %d of %d"), pos, count))
    end
    -- the strip: one pill per visible step, anchored from the right so the last one stays at the same place
    for i = 1, math.max(count, #ui.pills) do
        local pill = ui.pills[i]
        if not pill and i <= count then
            pill = ui.header:CreateTexture(nil, "ARTWORK")
            ui.pills[i] = pill
        end
        if pill then
            -- the step that is shown is taller: the place is clear without the colour
            pill:SetSize(52, (not start and i == pos) and 6 or 4)
        end
        if pill then
            pill:SetShown(i <= count and not single)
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
    ui.draft:SetText(start and "" or pos == 1 and Setup.QuickLine(Setup.choice) or Setup.DraftLine(Setup.choice))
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
    b.custom:Configure({ label = L("Anpassen", "Customise"), run = function()
        Setup.Customize()
    end })
    b.later:Configure({ label = L("Später", "Later"), run = function()
        Setup.Later()
    end })
    b.back.frame:SetShown(not start and pos > 1)
    b.custom.frame:SetShown(not start and pos == 1)
    if start then
        -- the first profile row is the primary action here
        b.next:Configure({ label = L("Neu einrichten", "Set up new"), run = function()
            Setup.Go(1)
        end })
    elseif pos == 1 or pos == count then
        -- an adjusted profile is written into only after a second, deliberate click
        local confirm = Setup.NeedsConfirm() and L("Wirklich überschreiben?", "Really overwrite?") or nil
        b.next:Configure({ label = L("Fertig", "Finish"), primary = true, enabled = Setup.Plan().ok, confirm = confirm,
            run = function()
                if not confirm and Setup.NeedsConfirm() then
                    -- the profile was changed while the window was open: this click only asks, like the drawn question
                    Setup.Refresh()
                    local f = b.next.frame
                    local click = f:GetScript("OnClick")
                    if click then
                        click(f, "LeftButton")
                    end
                    return
                end
                Setup.Finish()
            end })
    else
        b.next:Configure({ label = L("Weiter", "Next"), primary = true, run = function()
            Setup.Next()
        end })
    end
    Setup.RefreshNote()
end

-- Enter: the primary button of the footer, with its confirmation (an adjusted profile needs the second press as well).
-- On the start page and on the first step ("Fertig" right away) it does nothing: a profile must not start by accident.
function Setup.Enter()
    if not ui or Setup.onStart or not Setup.choice or Setup.step == 1 then
        return false
    end
    local f = ui.buttons.next.frame
    local click = f:GetScript("OnClick")
    if click then
        click(f, "LeftButton")
    end
    return true
end

-- The next or the previous design of the list (ns.VisualDesigns.List) for the pending choice.
function Setup.StepDesign(delta)
    local c = Setup.choice
    local VD = ns.VisualDesigns
    if not (c and VD) then
        return
    end
    local list = VD.List()
    local shown, at = VD.Resolved(c.visualDesign), 1
    for i, def in ipairs(list) do
        if def.id == shown then
            at = i
        end
    end
    Setup.Choose("visualDesign", list[(at - 1 + delta) % #list + 1].id)
end

-- The next or the previous arrangement (Presets.STYLES) for the pending choice.
function Setup.StepStyle(delta)
    local c = Setup.choice
    if not c then
        return
    end
    local list = Presets.STYLES
    local at = 1
    for i, id in ipairs(list) do
        if id == c.style then
            at = i
        end
    end
    Setup.Choose("style", list[(at - 1 + delta) % #list + 1])
end

-- The draft in one line: arrangement, design, density and what comes with it.
function Setup.DraftLine(c)
    c = c or Setup.choice
    if not c then
        return ""
    end
    local density = c.density
    for _, def in ipairs(Presets.DENSITIES) do
        if def.key == density then
            density = def.title
        end
    end
    local parts = { Presets.StyleName(c.style), c.visualDesign and Setup.DesignTitle(c.visualDesign) or "-",
        density or "-" }
    if c.exceptions and c.exceptions.HEALER then
        parts[#parts + 1] = L("eigenes Heilerlayout", "own healer layout")
    end
    if c.owner == true then
        parts[#parts + 1] = L("KennoBes Einstellungen", "KennoBe's settings")
    end
    return string.format(L("Entwurf: %s", "Draft: %s"), table.concat(parts, " · "))
end

-- True when "Fertig" writes into the current profile and that profile already holds changes of the player: the click needs a
-- second one to confirm.
function Setup.NeedsConfirm()
    local c = Setup.choice
    return c ~= nil and c.target ~= "newProfile" and Setup.ProfileHasChanges()
end

-- The check before saving ("Prüfen und fertig"): the steps of the details are shown from now on, the last of them opens.
function Setup.UseNow()
    if not Setup.choice then
        return false
    end
    Setup.detail = true
    Setup.Go(Setup.StepCount())
    return true
end

-- The line in the footer of the first step: what "Fertig" does. A fresh profile: the defaults that come with it; a new
-- profile: its name and that the current one stays; an adjusted current profile: that values in it are replaced.
function Setup.QuickLine(c, plan)
    c = c or Setup.choice
    plan = plan or Setup.Plan()
    if not (c and plan and plan.ok) then
        return ""
    end
    if c.target == "newProfile" then
        return string.format(L("„Fertig“ legt das Profil „%s“ neu an. „%s“ bleibt, wie es ist.",
            "“Finish” creates the profile “%s”. “%s” stays as it is."), Presets.NewProfileName(c.style, c.visualDesign),
            DB.profileName)
    elseif Setup.ProfileHasChanges() then
        return string.format(L("„Fertig“ ersetzt Werte in deinem Profil „%s“.", "“Finish” replaces values in your profile “%s”."),
            DB.profileName)
    end
    local density = c.density
    for _, def in ipairs(Presets.DENSITIES) do
        if def.key == density then
            density = def.title
        end
    end
    return string.format(L("Mit der Anordnung „%s“, der Dichte „%s“ und %d Modulen.",
        "With the arrangement “%s”, the density “%s” and %d modules."),
        Presets.StyleName(c.style), tostring(density or "-"), plan.modules and plan.modules.on or 0)
end

-- "Anpassen": the steps of the details are shown from now on; the first of them opens.
function Setup.Customize()
    if not Setup.choice then
        return false
    end
    Setup.detail = true
    Setup.Go(2)
    return true
end

-- The combat note of the last step; follows PLAYER_REGEN_DISABLED / PLAYER_REGEN_ENABLED while the window is open.
function Setup.RefreshNote()
    if not ui then
        return
    end
    ui.note:SetText(Setup.CanFinish() and C.inCombat() and L("Du bist im Kampf: Die Oberfläche wird nach dem Kampf aktiviert.",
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
        Setup.detail = false
    end
    Setup.step = 1
    -- a character that is not set up offers the profiles of the characters that are
    Setup.onStart = DB.Char().setupDone ~= true and #DB.SetUpProfiles() > 0
    ui.shownId = nil
    ui.frame:Show()
    E.On("PLAYER_REGEN_DISABLED", Setup.RefreshNote, "setup")
    -- after the combat the preview can make its real frames
    E.On("PLAYER_REGEN_ENABLED", Setup.AfterCombat, "setup")
    E.On("ZUI_SETUP_DONE", Setup.Started, "setup")
    E.On("ZUI_PROFILE_CHANGED", Setup.ProfileChanged, "setup")
    Setup.Refresh()
    return true
end

-- Another profile became active while the window is open: the choice stays, the target follows the new profile unless the
-- player chose it, and everything is shown for the new profile. Nothing is written.
function Setup.ProfileChanged()
    local c = Setup.choice
    if not c then
        return
    end
    if not Setup.targetChosen then
        c.target = Setup.ProfileHasChanges() and "newProfile" or "current"
    end
    Setup.Refresh()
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
    dropPlan()
    Setup.recovered = nil
    if not report.ok then
        Setup.report = report
        ns.Print(L("Die Einrichtung konnte nicht angewendet werden.", "The setup could not be applied."))
        if report.error == "layoutlimit" then
            ns.Print(L("Es sind höchstens 50 Layouts möglich. Lösche auf der Seite „Layouts“ nicht benötigte Layouts.",
                "At most 50 layouts are possible. Delete layouts you do not need on the Layouts page."))
        end
        if report.rolledBack == false then
            -- the way back did not complete: say where the player stands now and what is left; the summary offers to try
            -- the way back again (Setup.Recover)
            ns.Print(string.format(L("Nicht alles ließ sich zurücksetzen. Aktives Profil: „%s“.",
                "Not everything could be put back. Active profile: “%s”."), tostring(DB.profileName)))
            local left = Setup.LeftoverText(report)
            if left then
                ns.Print(left)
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
    for _, e in ipairs(report.exceptions or {}) do
        ns.Print(string.format(L("%s verwenden jetzt das Layout „%s“.", "%s now use the layout “%s”."),
            ns.Names.Role(e.role), e.name))
    end
    local cleared = report.clearedExceptions or {}
    if #cleared > 0 then
        -- earlier exceptions that were switched off stay off: set to the default, with the undo of the page "Layouts"
        local list = Kit.ExceptionList(cleared)
        Kit.OfferExceptionUndo(cleared, string.format(L("Frühere Ausnahmen auf Standard gesetzt: %s",
            "Earlier exceptions set to the default: %s"), list))
        ns.Print(string.format(L("Frühere Ausnahmen auf Standard gesetzt: %s. Rückgängig unter „Layouts“.",
            "Earlier exceptions set to the default: %s. Undo on the “Layouts” page."), list))
    end
    if combat then
        Setup.CombatHint()
    end
    return true
end

-- What a failed apply left (report.recovery.leftovers) in one sentence, nil when nothing is left.
function Setup.LeftoverText(report)
    local parts = {}
    for _, left in ipairs(report and report.recovery and report.recovery.leftovers or {}) do
        if left.kind == "profile" then
            parts[#parts + 1] = string.format(L("Profil „%s“", "profile “%s”"), left.name)
        elseif left.kind == "layout" then
            parts[#parts + 1] = string.format(L("Layout „%s“", "layout “%s”"), left.name)
        elseif left.kind == "settings" then
            parts[#parts + 1] = string.format(L("geänderte Einstellungen in „%s“", "changed settings in “%s”"), left.name)
        elseif left.kind == "role" then
            local role = Presets.isRole[left.name] and ns.Names.Role(left.name) or L("Automatisch", "Automatic")
            parts[#parts + 1] = string.format(L("Rolle „%s“", "role “%s”"), role)
        end
    end
    if #parts == 0 then
        return nil
    end
    return string.format(L("Übrig: %s.", "Left: %s."), table.concat(parts, ", "))
end

-- "Erneut zurücksetzen" after a failed apply that could not put everything back: the same way back once more
-- (Presets.Recover). Setup.recovered says how it went (true: everything is back); the summary shows it.
function Setup.Recover()
    local report = Setup.report
    if not (report and report.ok == false and report.recovery) then
        return false
    end
    local done = Presets.Recover(report) == true
    Setup.recovered = done
    if done then
        ns.Print(L("Alles ist zurückgesetzt.", "Everything is put back."))
    else
        ns.Print(L("Es ließ sich wieder nicht alles zurücksetzen.", "Again not everything could be put back."))
        local left = Setup.LeftoverText(report)
        if left then
            ns.Print(left)
        end
    end
    Setup.Refresh()
    return done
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
    Setup.detail = true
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
