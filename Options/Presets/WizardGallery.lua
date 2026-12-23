local ADDON, ns = ...

local C, D, E, L, DB = ns.C, ns.D, ns.E, ns.L, ns.DB
local Presets, Setup = ns.Presets, ns.Setup
local Kit = ns.Config.Kit

-- The gallery of the finished layouts (#47): the five arrangements of the shared template one by one in the large preview
-- (WizardStage.lua, the same plan and geometry as the setup), each with a sentence, the situation and the role of the example,
-- and "Mein aktuelles Layout" against it in one click (the same sample people). Opened from the Layouts page of the settings
-- (ns.Setup.OpenGallery). Looking writes nothing. The actions change the layouts only, never a setting, design or module:
--   "Als Standard übernehmen"       the default layout gets the arrangement; a default with own changes is kept as it is
--                                    (asked first) and a new layout of the arrangement becomes the default
--   "Als eigenes Layout speichern"  a new layout of the arrangement (Presets.Apply, apply = "layout"); the default stays
--   "Im Spiel ausprobieren"         Presets.Trial: the real HUD on the arrangement, with a bar "Übernehmen" / "Verwerfen";
--                                    after a reload or "Verwerfen" everything is as before
-- In combat the gallery only shows: the actions wait for its end. The window, its stage and the bar of the trial are made on
-- first use; closing ends the previews and takes the event handlers off.

local Gallery = { index = 1, compare = false }
Setup.Gallery = Gallery

local WIDTH, HEIGHT, PAD = 1440, 860, 24
local STAGE_H = 600
local STAGE_W = WIDTH - 2 * PAD
local ui

local function inCombat()
    return C.inCombat() == true
end

local function styleId()
    return Presets.STYLES[Gallery.index] or Presets.STYLES[1]
end

-- The choice of the gallery: the arrangement on the current profile, only the arrangement (apply = "layout").
local function choiceOf(style)
    local c = Presets.Suggest()
    c.style = style
    c.target = "current"
    c.apply = "layout"
    c.keepCopy = false
    c.exceptions = nil
    return c
end
Gallery.Choice = choiceOf

-- The layout the view uses now on this profile (the trial counts as the default it stands in for).
local function currentLayout(view)
    local Layout = ns.Layout
    local name = Layout.Effective(Setup.VIEW_GEO[view.situation][1], view.role)
    if Presets.Trial.Is(name) then
        name = DB.profile.activeLayout
    end
    local layouts = DB.profile and DB.profile.layouts or {}
    return name, layouts[name]
end
Gallery.CurrentLayout = currentLayout

-- The geometry of the view: the template of the arrangement, or the current layout (its base with its own changes).
function Gallery.Geometry(view)
    view = view or Gallery.view
    local g = Setup.VIEW_GEO[view.situation] or Setup.VIEW_GEO.solo
    local o = { role = view.role, situation = g[1], bracket = g[2], base = "profile" }
    if Gallery.compare then
        local _, layout = currentLayout(view)
        if not (layout and (Presets.Parse(layout.base) or layout.base == "default")) then
            return nil
        end
        o.items = layout.items
        return Presets.Geometry(layout.base, o)
    end
    local plan = Presets.Plan(choiceOf(styleId()))
    if not plan.ok then
        return nil
    end
    return Presets.Geometry(plan.key, o)
end

-- The default layout of the profile and whether it holds own changes (then it is kept and a new layout becomes the default).
function Gallery.DefaultState()
    local layouts = DB.profile and DB.profile.layouts or {}
    local name = DB.profile and DB.profile.activeLayout
    if type(name) ~= "string" or not layouts[name] then
        return nil, nil, false
    end
    local layout = layouts[name]
    local custom = next(layout.items or {}) ~= nil
        or (layout.base ~= "default" and not Presets.IsShared(layout.base))
    return name, layout, custom
end

-- "Als Standard übernehmen" for arrangement `style`. An untouched default gets the template; a default with own changes stays
-- and a new layout of the arrangement becomes the default. Returns ok, the name of the default, and the reason when not.
function Gallery.ApplyDefault(style)
    style = style or styleId()
    if inCombat() then
        return false, nil, "combat"
    end
    if Presets.Trial.Name() then
        Presets.Trial.Cancel()
    end
    local Layout = ns.Layout
    local c = choiceOf(style)
    local plan = Presets.Plan(c)
    if not plan.ok then
        return false, nil, plan.error
    end
    local name, _, custom = Gallery.DefaultState()
    if name and not custom then
        local ok, why = Layout.SetBase(name, plan.key)
        if not ok then
            return false, nil, why
        end
        if Layout.held and Layout.held ~= name then
            Layout.Release()
        end
        return true, name
    end
    local report = Presets.Apply(c)
    if not report.ok then
        return false, nil, report.error
    end
    local made = report.layout and report.layout.name
    local ok, why = Layout.SetDefault(made)
    if not ok then
        return false, nil, why
    end
    Layout.Release()
    return true, made
end

-- "Als eigenes Layout speichern": a new layout of the arrangement under a free name; the default stays. Returns ok, name.
function Gallery.SaveOwn(style)
    style = style or styleId()
    if inCombat() then
        return false, nil, "combat"
    end
    if Presets.Trial.Name() then
        Presets.Trial.Cancel()
    end
    local report = Presets.Apply(choiceOf(style))
    if not report.ok then
        return false, nil, report.error
    end
    -- the new layout is not used now: the default keeps applying
    ns.Layout.Release()
    return true, report.layout and report.layout.name
end

-- Window -----------------------------------------------------------------------------------------------------------------------

local function message(text)
    if ui then
        ui.message:SetText(text or "")
    end
end

local function errorText(why)
    if why == "combat" then
        return L("Im Kampf geht das nicht. Versuche es nach dem Kampf.", "Not possible in combat. Try again after combat.")
    elseif why == "layoutlimit" then
        return L("Es sind höchstens 50 Layouts möglich. Lösche auf der Seite „Layouts“ nicht benötigte Layouts.",
            "At most 50 layouts are possible. Delete layouts you do not need on the Layouts page.")
    end
    return L("Das hat nicht geklappt. Es wurde nichts geändert.", "That did not work. Nothing was changed.")
end

local function build()
    local frame = CreateFrame("Frame", "ZenialUIGallery", ns.Root)
    frame:SetSize(WIDTH, HEIGHT)
    frame:SetPoint("CENTER", ns.Root, "CENTER", 0, 0)
    frame:SetFrameStrata("DIALOG")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:EnableKeyboard(true)
    frame:Hide()
    D.panel(frame, { surface = "bg", alpha = 1 })
    ui = { frame = frame }
    local title = Kit.Text(frame, "strong", "title", "text")
    title:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -18)
    title:SetText(L("Fertige Layouts", "Finished layouts"))
    ui.sub = Kit.Text(frame, "body", "body", "muted")
    ui.sub:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -44)
    ui.sub:SetText(L("Ansehen ändert nichts. Gespeichert wird erst mit einer der Tasten unten.",
        "Looking changes nothing. Only the buttons below save something."))
    -- the arrangement: arrows, name and sentence
    ui.prev = Kit.Button(frame)
    ui.prev.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -78)
    ui.name = Kit.Text(frame, "strong", "label", "text", "CENTER")
    ui.name:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 50, -82)
    ui.name:SetWidth(220)
    ui.next = Kit.Button(frame)
    ui.next.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 276, -78)
    ui.desc = Kit.Text(frame, "body", "body", "muted")
    ui.desc:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 340, -84)
    ui.desc:SetPoint("RIGHT", frame, "RIGHT", -PAD - 380, 0)
    ui.desc:SetWordWrap(false)
    -- template or my layout: one click
    ui.showTemplate = Kit.Button(frame)
    ui.showMine = Kit.Button(frame)
    ui.showMine.frame:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, -78)
    ui.showTemplate.frame:SetPoint("RIGHT", ui.showMine.frame, "LEFT", -6, 0)
    ui.view = Setup.ViewButtons(frame)
    ui.stageY = -118 - Kit.BUTTON_H - 8
    ui.stage = ns.SetupStage.New(frame, STAGE_W, STAGE_H)
    ui.stage.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, ui.stageY)
    ui.empty = Kit.Text(frame, "body", "body", "muted", "CENTER")
    ui.empty:SetPoint("CENTER", ui.stage.frame, "CENTER", 0, 0)
    ui.caption = Kit.Text(frame, "body", "small", "muted")
    ui.caption:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, ui.stageY - STAGE_H - 6)
    ui.caption:SetPoint("RIGHT", frame, "RIGHT", -PAD, 0)
    ui.caption:SetWordWrap(false)
    ui.message = Kit.Text(frame, "body", "small", "warning")
    ui.message:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 62)
    ui.message:SetPoint("RIGHT", frame, "RIGHT", -PAD, 0)
    ui.message:SetWordWrap(false)
    -- the actions
    ui.cancel = Kit.Button(frame)
    ui.cancel.frame:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 18)
    ui.apply = Kit.Button(frame)
    ui.apply.frame:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, 18)
    ui.save = Kit.Button(frame)
    ui.save.frame:SetPoint("RIGHT", ui.apply.frame, "LEFT", -10, 0)
    ui.try = Kit.Button(frame)
    ui.try.frame:SetPoint("RIGHT", ui.save.frame, "LEFT", -10, 0)
    frame:SetScript("OnKeyDown", function(self, key)
        local handled = true
        if key == "ESCAPE" then
            Gallery.Close()
        elseif key == "LEFT" then
            Gallery.Step(-1)
        elseif key == "RIGHT" then
            Gallery.Step(1)
        else
            handled = false
        end
        if self.SetPropagateKeyboardInput then
            C.call(self.SetPropagateKeyboardInput, self, not handled)
        end
    end)
    frame:SetScript("OnHide", function()
        E.OffAll("setup_gallery")
        ui.stage:Release()
    end)
end

-- The bar of a running trial at the top of the screen: what runs, "Übernehmen", "Verwerfen" and back to the gallery.
local function trialBar()
    if ui.bar then
        return ui.bar
    end
    local bar = CreateFrame("Frame", "ZenialUIGalleryTrial", ns.Root)
    bar:SetSize(760, 52)
    bar:SetPoint("TOP", ns.Root, "TOP", 0, -90)
    bar:SetFrameStrata("DIALOG")
    bar:EnableMouse(true)
    bar:Hide()
    D.panel(bar, { surface = "bg", alpha = 0.96 })
    ui.bar = bar
    bar.text = Kit.Text(bar, "strong", "body", "text")
    bar.text:SetPoint("LEFT", bar, "LEFT", 16, 0)
    bar.text:SetPoint("RIGHT", bar, "RIGHT", -340, 0)
    bar.text:SetWordWrap(false)
    bar.keep = Kit.Button(bar)
    bar.keep.frame:SetPoint("RIGHT", bar, "RIGHT", -12, 0)
    bar.drop = Kit.Button(bar)
    bar.drop.frame:SetPoint("RIGHT", bar.keep.frame, "LEFT", -8, 0)
    bar.back = Kit.Button(bar)
    bar.back.frame:SetPoint("RIGHT", bar.drop.frame, "LEFT", -8, 0)
    bar:SetScript("OnHide", function()
        E.OffAll("setup_gallery_trial")
    end)
    return bar
end

function Gallery.RefreshTrial()
    local bar = ui and ui.bar
    if not bar then
        return
    end
    local running = Presets.Trial.Name() ~= nil
    if not running then
        bar:Hide()
        return
    end
    local combat = inCombat()
    bar.text:SetText(combat and L("Probe läuft. Übernehmen geht nach dem Kampf.", "Trial running. Keeping works after combat.")
        or string.format(L("Probe: „%s“. Nichts ist gespeichert.", "Trial: “%s”. Nothing is saved."),
            Presets.StyleName(Gallery.trialStyle or styleId())))
    bar.keep:Configure({ label = L("Übernehmen", "Keep"), primary = true, enabled = not combat, run = function()
        Gallery.KeepTrial()
    end })
    bar.drop:Configure({ label = L("Verwerfen", "Discard"), run = function()
        Gallery.DiscardTrial()
    end })
    bar.back:Configure({ label = L("Zur Galerie", "To the gallery"), run = function()
        bar:Hide()
        Setup.OpenGallery(Gallery.trialStyle)
    end })
    bar:Show()
end

-- "Im Spiel ausprobieren": the real HUD on the arrangement; the gallery steps aside for the bar of the trial.
function Gallery.Try(style)
    style = style or styleId()
    if inCombat() then
        return false, "combat"
    end
    local result = Presets.Trial.Start(choiceOf(style))
    if not result.ok then
        message(errorText(result.error))
        return false, result.error
    end
    Gallery.trialStyle = style
    if not ui then
        build()
    end
    trialBar()
    ui.frame:Hide()
    E.On("PLAYER_REGEN_DISABLED", Gallery.RefreshTrial, "setup_gallery_trial")
    E.On("PLAYER_REGEN_ENABLED", Gallery.RefreshTrial, "setup_gallery_trial")
    E.On("ZUI_PROFILE_CHANGED", Gallery.RefreshTrial, "setup_gallery_trial")
    Gallery.RefreshTrial()
    return true
end

-- "Übernehmen" of the trial: the arrangement becomes the default (like "Als Standard übernehmen"; a default with own changes
-- stays as a layout of its own).
function Gallery.KeepTrial()
    local style = Gallery.trialStyle or styleId()
    local ok, name, why = Gallery.ApplyDefault(style)
    if ui and ui.bar then
        ui.bar:Hide()
    end
    if ok then
        ns.Print(string.format(L("„%s“ ist jetzt dein Standardlayout.", "“%s” is now your default layout."), name))
    else
        ns.Print(errorText(why))
    end
    return ok
end

-- "Verwerfen": the trial goes without a trace.
function Gallery.DiscardTrial()
    Presets.Trial.Cancel()
    if ui and ui.bar then
        ui.bar:Hide()
    end
    return true
end

function Gallery.Refresh()
    if not (ui and ui.frame:IsShown()) then
        return
    end
    Setup.FitScale(ui.frame)
    local style = styleId()
    local combat = inCombat()
    local view = Gallery.view
    ui.prev:Configure({ label = "<", width = 40, run = function()
        Gallery.Step(-1)
    end })
    ui.next:Configure({ label = ">", width = 40, run = function()
        Gallery.Step(1)
    end })
    ui.name:SetText(string.format("%s  (%d/%d)", Presets.StyleName(style), Gallery.index, #Presets.STYLES))
    ui.desc:SetText(Setup.STYLE_TEXT[style] or "")
    ui.showTemplate:Configure({ label = L("Vorlage", "Template"), primary = not Gallery.compare, run = function()
        Gallery.SetCompare(false)
    end })
    ui.showMine:Configure({ label = L("Mein aktuelles Layout", "My current layout"), primary = Gallery.compare, run = function()
        Gallery.SetCompare(true)
    end })
    Setup.ConfigureView(ui.view, ui.frame, PAD, -118, WIDTH - PAD, view, function(field, value)
        if field == "situation" and Setup.VIEW_GEO[value] or field == "role" and Presets.isRole[value] then
            Gallery.view[field] = value
            Gallery.Refresh()
        end
    end)
    local geo = Gallery.Geometry(view)
    if geo then
        ui.stage:Set(geo, { labels = true })
        ui.empty:SetText("")
    else
        ui.stage:Release()
        ui.stage.blocks.frame:Hide()
        ui.empty:SetText(L("Für dieses Layout gibt es keine Vorschau.", "There is no preview for this layout."))
    end
    if geo then
        ui.stage.blocks.frame:Show()
    end
    local mine = currentLayout(view)
    ui.caption:SetText(Gallery.compare and string.format(L("Dein Layout „%s“ in dieser Situation.",
        "Your layout “%s” in this situation."), tostring(mine))
        or string.format(L("Vorlage „%s“ mit deinen Einstellungen. Dein Layout in dieser Situation: „%s“.",
            "Template “%s” with your settings. Your layout in this situation: “%s”."), Presets.StyleName(style), tostring(mine)))
    local _, _, custom = Gallery.DefaultState()
    ui.cancel:Configure({ label = L("Schließen", "Close"), run = function()
        Gallery.Close()
    end })
    ui.apply:Configure({ label = L("Als Standard übernehmen", "Use as default"), primary = true, enabled = not combat,
        confirm = custom and L("Neues Layout als Standard?", "New layout as default?") or nil, run = function()
            local ok, name, why = Gallery.ApplyDefault(style)
            message(ok and string.format(L("„%s“ ist jetzt dein Standardlayout.", "“%s” is now your default layout."), name)
                or errorText(why))
            Gallery.Refresh()
        end })
    ui.save:Configure({ label = L("Als eigenes Layout speichern", "Save as own layout"), enabled = not combat, run = function()
        local ok, name, why = Gallery.SaveOwn(style)
        message(ok and string.format(L("Gespeichert als „%s“. Dein Standard bleibt.", "Saved as “%s”. Your default stays."),
            name) or errorText(why))
        Gallery.Refresh()
    end })
    ui.try:Configure({ label = L("Im Spiel ausprobieren", "Try in game"), enabled = not combat, run = function()
        Gallery.Try(style)
    end })
    if combat then
        message(L("Im Kampf nur ansehen. Speichern geht nach dem Kampf.", "In combat you can only look. Saving works after combat."))
    elseif custom and ui.message:GetText() == "" then
        message(L("Dein Standardlayout hat eigene Änderungen. Es bleibt erhalten, ein neues Layout wird Standard.",
            "Your default layout has own changes. It is kept and a new layout becomes the default."))
    end
end

function Gallery.Step(delta)
    local n = #Presets.STYLES
    Gallery.index = (Gallery.index - 1 + delta) % n + 1
    Gallery.compare = false
    message("")
    Gallery.Refresh()
end

function Gallery.Select(style)
    for i, id in ipairs(Presets.STYLES) do
        if id == style then
            Gallery.index = i
        end
    end
    Gallery.Refresh()
end

function Gallery.SetCompare(on)
    Gallery.compare = on == true
    Gallery.Refresh()
end

function Gallery.IsOpen()
    return ui ~= nil and ui.frame:IsShown() == true
end

-- Closes the gallery; a trial that is not running stays as it was (nothing to undo: looking wrote nothing).
function Gallery.Close()
    if ui and ui.frame:IsShown() then
        ui.frame:Hide()
    end
end

function Gallery.UI()
    return ui
end

-- Opens the gallery, on arrangement `style` (default: the one of the default layout, else the first).
function Setup.OpenGallery(style)
    if not ui then
        build()
    end
    if not style then
        local _, layout = Gallery.DefaultState()
        style = layout and Presets.Parse(layout.base) or nil
    end
    Gallery.index = 1
    for i, id in ipairs(Presets.STYLES) do
        if id == style then
            Gallery.index = i
        end
    end
    local S = ns.Situation
    local situation = S and S.current
    if situation == "raid" then
        situation = "raid25"
    end
    Gallery.view = { situation = Setup.VIEW_GEO[situation] and situation or "solo",
        role = Presets.isRole[S and S.role] and S.role or "DAMAGER" }
    Gallery.compare = false
    ui.message:SetText("")
    ui.frame:Show()
    if ui.frame.Raise then
        ui.frame:Raise()
    end
    E.On("PLAYER_REGEN_DISABLED", Gallery.Refresh, "setup_gallery")
    E.On("PLAYER_REGEN_ENABLED", Gallery.Refresh, "setup_gallery")
    E.On("ZUI_PROFILE_CHANGED", Gallery.Refresh, "setup_gallery")
    Gallery.Refresh()
    return true
end
