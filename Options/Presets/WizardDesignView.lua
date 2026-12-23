local ADDON, ns = ...

local C, D, E, L = ns.C, ns.D, ns.E, ns.L
local Setup = ns.Setup
local Kit = ns.Config.Kit

-- "Design ansehen" of the setup: the current design and the chosen one side by side, large, on the same sample people
-- (WizardStage.lua: the player, a target with a long name, a cast bar and a party with an injured member who has a debuff).
-- Every side is a stage of its own with a fixed small screen, so the frames have the size they have in the game. The design
-- of each side is given to the drawing only (SetupStage.WithDesign); nothing is written. Built on first use, frames kept,
-- previews ended when the window closes.

local WIDTH, HEIGHT, PAD = 1040, 540, 24
local SIDE_W = (WIDTH - 3 * PAD) / 2
local SIDE_H = 380
local ui

-- The sample screen of one side: root units of a small screen, the frames at sizes the game uses.
local function sampleGeometry()
    local W, H = 620, 470
    -- the player with the class bar and the cast bar under it, the target beside it, the party at the bottom left and a row of
    -- action buttons beside the party
    local items = {
        player = { l = 20, b = H - 20 - 52, w = 240, h = 52, state = "shown" },
        target = { l = 300, b = H - 20 - 52, w = 290, h = 52, state = "shown" },
        classbar = { l = 20, b = H - 20 - 52 - 8 - 12, w = 240, h = 12, state = "shown" },
        castbar_player = { l = 20, b = H - 20 - 52 - 8 - 12 - 10 - 22, w = 260, h = 22, state = "shown" },
        party = { l = 20, b = 20, w = 190, h = 5 * 50 - 6, state = "shown" },
        actionbar1 = { l = 236, b = 20, w = 6 * 40 - 4, h = 2 * 40 - 4, state = "shown" },
    }
    local GF = ns.GroupFrames
    -- the party as the group frames place it: their settings with a column of five members of this size
    local spec
    local gs = GF and GF.settings and GF.settings("party")
    if gs and GF.Spec then
        local sample = setmetatable({ width = 190, height = 44, growth = "DOWN", spacing = 6, showPlayer = true },
            { __index = gs })
        spec = GF.Spec("party", sample, nil)
    end
    return { key = "design", screen = { W = W, H = H, CW = W }, items = items,
        order = { "party", "actionbar1", "player", "classbar", "target", "castbar_player" }, groups = { party = spec },
        view = { bracket = 1 } }
end
Setup.DesignSample = sampleGeometry

local function build()
    local frame = CreateFrame("Frame", "ZenialUIDesignView", ns.Root)
    frame:SetSize(WIDTH, HEIGHT)
    frame:SetPoint("CENTER", ns.Root, "CENTER", 0, 0)
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:EnableKeyboard(true)
    frame:Hide()
    D.panel(frame, { surface = "bg", alpha = 1 })
    ui = { frame = frame, sides = {} }
    local title = Kit.Text(frame, "strong", "title", "text")
    title:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -18)
    title:SetText(L("Design ansehen", "View design"))
    local sub = Kit.Text(frame, "body", "body", "muted")
    sub:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -44)
    sub:SetText(L("Gespeichert wird erst mit „Fertig“.", "Nothing is saved before “Finish”."))
    for i, key in ipairs({ "current", "chosen" }) do
        local x = PAD + (i - 1) * (SIDE_W + PAD)
        local side = {}
        side.title = Kit.Text(frame, "strong", "label", "text")
        side.title:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -80)
        side.title:SetWidth(SIDE_W)
        side.title:SetWordWrap(false)
        side.stage = ns.SetupStage.New(frame, SIDE_W, SIDE_H)
        side.stage.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -104)
        ui.sides[key] = side
    end
    ui.close = Kit.Button(frame)
    ui.close.frame:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, 16)
    ui.note = Kit.Text(frame, "body", "small", "muted")
    ui.note:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 22)
    ui.note:SetText("")
    frame:SetScript("OnKeyDown", function(self, key)
        local handled = key == "ESCAPE"
        if handled then
            Setup.CloseDesignView()
        end
        if self.SetPropagateKeyboardInput then
            C.call(self.SetPropagateKeyboardInput, self, not handled)
        end
    end)
    frame:SetScript("OnHide", function()
        E.OffAll("setup_design")
        for _, side in pairs(ui.sides) do
            side.stage:Release()
        end
    end)
end

-- The design the profile has now (nil: the saved one is drawn as it is).
local function savedDesign()
    local VD = ns.VisualDesigns
    return VD and VD.Selected and VD.Selected() or nil
end

function Setup.RefreshDesignView()
    if not (ui and ui.frame:IsShown()) then
        return
    end
    Setup.FitScale(ui.frame)
    local c = Setup.choice
    local chosen = c and c.visualDesign
    local now = savedDesign()
    local geo = sampleGeometry()
    ui.sides.current.title:SetText(string.format(L("Jetzt: %s", "Now: %s"), now and Setup.DesignTitle(now) or "-"))
    ui.sides.chosen.title:SetText(string.format(L("Gewählt: %s", "Chosen: %s"), chosen and Setup.DesignTitle(chosen) or "-"))
    ui.sides.current.stage:Set(geo, { design = now, anyClass = true })
    ui.sides.chosen.stage:Set(geo, { design = chosen, anyClass = true })
    ui.note:SetText(C.inCombat() and L("Im Kampf zeigt die Vorschau nur die Plätze.", "In combat the preview shows the places only.")
        or "")
    ui.close:Configure({ label = L("Schließen", "Close"), primary = true, run = function()
        Setup.CloseDesignView()
    end })
end

function Setup.OpenDesignView()
    if not ui then
        build()
    end
    ui.frame:Show()
    if ui.frame.Raise then
        ui.frame:Raise()
    end
    E.On("PLAYER_REGEN_ENABLED", Setup.RefreshDesignView, "setup_design")
    Setup.RefreshDesignView()
    return true
end

function Setup.CloseDesignView()
    if ui and ui.frame:IsShown() then
        ui.frame:Hide()
    end
end

function Setup.DesignViewUI()
    return ui
end
