local ADDON, ns = ...

local C, E, D = ns.C, ns.E, ns.D
local Kit, SK = ns.Kit, ns.Skins

local type, ipairs, pairs, max = type, ipairs, pairs, math.max

-- Area "micromenu": a ZenialUI panel behind the row of micro buttons and an accent highlight under the button the
-- mouse is on. The menu and its buttons are an Edit Mode system: they keep their positions, their order, their size and
-- their state; the panel and the highlight are own frames and textures of the menu that anchor to it. The client's
-- camelot art behind the buttons (MicroMenu.BorderArt and BackgroundArt, Camelot/MainMenuBarMicroMenu.xml) becomes
-- transparent while the panel is on. With the own micro menu of the action bars (Modules/ActionBars/MicroMenu.lua) the buttons
-- hang below its holder: highlight and panel then sit on the holder, and the art around the empty MicroMenu stays hidden.
--
-- Option "own buttons" (micromenuButtons, off by default): every micro button gets a flat face of its own, a plate in the
-- surface colour with a one-pixel border and a pictogram of Media/Textures/MicroIcons.tga in the text colour. The face is a
-- child frame of the button without mouse input, so the button keeps every click, tooltip, key binding mode and drag. The
-- button's own art (the four state textures, Background, PushedBackground, the character portrait with its shadows, the
-- guild emblem, the performance bar of the game menu button) goes to alpha 0 and is brought back when the option or the
-- area goes off. Blizzard sets some of those alphas itself (SetNormal and SetPushed reset the highlight, the leave script
-- resets the normal texture), so the art is made transparent again after each of those calls. FlashBorder, FlashContent and
-- NotificationOverlay stay as they are: they signal alerts. The states come from the client: IsEnabled (disabled: the icon
-- gets dimmer), the shown PushedBackground (the button's window is open: accent border) and the mouse scripts (pressed:
-- darker plate, icon one pixel lower).
local AREA = "micromenu"

-- Camelot/MicroMenuContainerOverrides.lua (GenerateButtonInfos): the buttons of the menu
local BUTTONS = { "CharacterMicroButton", "ProfessionMicroButton", "SpellbookMicroButton", "TalentMicroButton",
    "LegacyMicroButton", "QuestLogMicroButton", "HousingMicroButton", "GuildMicroButton", "LFDMicroButton",
    "CollectionsMicroButton", "EJMicroButton", "HelpMicroButton", "StoreMicroButton", "MainMenuMicroButton" }
local ART = { "BorderArt", "BackgroundArt" }
local PAD = 6

-- Own buttons. The frame of a button is 32 x 40 and the menu lays the buttons out 5 units into each other (childXPadding -5,
-- the own menu's default spacing is -5, too): the plate is 25 wide, so the plates keep a gap of 2 at that spacing, and 30
-- high, centred in the frame.
local ICONS = { CharacterMicroButton = "character", ProfessionMicroButton = "professions",
    SpellbookMicroButton = "spellbook", TalentMicroButton = "talents", LegacyMicroButton = "legacy",
    QuestLogMicroButton = "quest", HousingMicroButton = "housing", GuildMicroButton = "guild", LFDMicroButton = "group",
    CollectionsMicroButton = "collections", EJMicroButton = "guide", HelpMicroButton = "help",
    StoreMicroButton = "shop", MainMenuMicroButton = "menu" }
local NEUTRAL = "dot" -- a button the table does not know
local PLATE_W, PLATE_H, ICON = 25, 30, 22
local PRESSED = 0.72       -- the plate's colour while the mouse is down
local DISABLED_ICON = 0.6  -- on top of the alpha 0.5 the client gives a disabled button
-- Main Menu Bar Micro Buttons (MainMenuBarMicroButtons.xml): the state textures come from the button's own methods, the rest
-- are parent keys; the ones a button does not have are skipped
local GETTERS = { "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture", "GetHighlightTexture" }
local ART_KEYS = { "Background", "PushedBackground", "Portrait", "Shadow", "PushedShadow", "Emblem", "HighlightEmblem",
    "MainMenuBarPerformanceBar" }

local state = { hooked = setmetatable({}, { __mode = "k" }), ownHooked = setmetatable({}, { __mode = "k" }) }
local faces = setmetatable({}, { __mode = "k" }) -- button -> { button, frame, panel, icon, pressed, key }

local function menu()
    local frame = _G.MicroMenu
    return type(frame) == "table" and frame or nil
end

-- The holder of the own micro menu while it is on.
local function ownHolder()
    local AB = ns.AB
    return AB and AB.MicroHolder and AB.MicroHolder() or nil
end

-- The frame the buttons hang below.
local function target()
    return ownHolder() or menu()
end

-- The highlight: a fill and a line of the accent colour, under the button's own art (the menu's level), drawn on a frame
-- of its own so the panel can be switched off without it.
local function highlight()
    if state.hover then
        return state.hover
    end
    local parent = target()
    local frame = CreateFrame("Frame", nil, parent)
    frame:EnableMouse(false)
    frame:SetFrameLevel(parent:GetFrameLevel())
    local fill = frame:CreateTexture(nil, "BACKGROUND")
    local line = frame:CreateTexture(nil, "BORDER")
    local function paint()
        local r, g, b = D.color("accent")
        fill:SetColorTexture(r, g, b, 0.18)
        line:SetColorTexture(r, g, b, 1)
        line:SetHeight(Kit.Px(frame:GetParent() or parent, 2))
    end
    D.register(frame, paint)
    paint(frame)
    frame:Hide()
    state.hover = { frame = frame, fill = fill, line = line }
    return state.hover
end

-- Own buttons ---------------------------------------------------------------------------------------------------------------

-- The option, while the module runs and the area is on.
local function ownActive()
    local cfg = SK.Active(AREA)
    return cfg ~= nil and cfg.micromenuButtons == true
end

-- The micro buttons: the ones the client names and every other child of the frame they hang below that has a layoutIndex
-- (a button a later client adds).
local function micro()
    local list, seen = {}, {}
    local function add(button)
        if type(button) == "table" and not seen[button] and type(button.HookScript) == "function" then
            seen[button] = true
            list[#list + 1] = button
        end
    end
    for _, name in ipairs(BUTTONS) do
        add(_G[name])
    end
    local parent = target()
    if parent and type(parent.GetChildren) == "function" then
        for _, child in ipairs({ parent:GetChildren() }) do
            if type(child) == "table" and type(child.layoutIndex) == "number" then
                add(child)
            end
        end
    end
    return list
end

-- The button's own art goes to alpha 0 (called again after each client call that sets an alpha), and comes back.
local function strip(button)
    for _, getter in ipairs(GETTERS) do
        if type(button[getter]) == "function" then
            Kit.HideArt(button[getter](button))
        end
    end
    for _, key in ipairs(ART_KEYS) do
        Kit.HideArt(button[key])
    end
end

local function unstrip(button)
    for _, getter in ipairs(GETTERS) do
        if type(button[getter]) == "function" then
            Kit.RestoreArt(button[getter](button))
        end
    end
    for _, key in ipairs(ART_KEYS) do
        Kit.RestoreArt(button[key])
    end
end

-- Size and scale of the face in the units of the button: the plate is 25 x 30 of its units whatever scale the menu has.
local function layout(rec)
    local scale = Kit.Scale(rec.button)
    rec.frame:SetScale(scale)
    rec.frame:SetSize(ns.Pixel.snap(PLATE_W / scale), ns.Pixel.snap(PLATE_H / scale))
    rec.icon:SetSize(ns.Pixel.snap(ICON / scale), ns.Pixel.snap(ICON / scale))
end

-- Plate, border and icon from the client's state of the button. Skipped while nothing changed.
local function paint(rec)
    local button = rec.button
    local enabled = true
    if type(button.IsEnabled) == "function" then
        enabled = button:IsEnabled() ~= false
    end
    local art = button.PushedBackground
    local open = enabled and type(art) == "table" and type(art.IsShown) == "function" and art:IsShown() == true
    local down = enabled and rec.pressed == true
    local key = (down and 1 or 0) + (enabled and 2 or 0) + (open and 4 or 0)
    if rec.key == key then
        return
    end
    rec.key = key
    if down then
        local r, g, b = D.color("raised")
        rec.panel:SetColor(r * PRESSED, g * PRESSED, b * PRESSED)
    else
        rec.panel:SetColor(nil)
    end
    if open then
        local r, g, b = D.color("accent")
        rec.panel:SetBorderColor(r, g, b, 1)
    else
        rec.panel:SetBorderColor(nil)
    end
    rec.icon:SetAlpha(enabled and 1 or DISABLED_ICON)
    local shift = down and Kit.Px(rec.frame, 1) or 0
    rec.icon:ClearAllPoints()
    rec.icon:SetPoint("CENTER", rec.frame, "CENTER", shift, -shift)
end

local function restyle(rec)
    layout(rec)
    rec.icon:SetVertexColor(D.color("text"))
    rec.key = nil
    paint(rec)
end

local function newFace(button)
    local frame = CreateFrame("Frame", nil, button)
    frame:EnableMouse(false)
    -- below the button's own regions: FlashBorder, FlashContent and the notification stay above the plate
    frame:SetFrameLevel(max(button:GetFrameLevel() - 1, 0))
    frame:SetPoint("CENTER", button, "CENTER", 0, 0)
    local rec = { button = button, frame = frame, pressed = false }
    rec.panel = D.panel(frame, { surface = "raised", shadow = false })
    rec.icon = frame:CreateTexture(nil, "ARTWORK")
    local name = type(button.GetName) == "function" and button:GetName() or nil
    D.setMicroIcon(rec.icon, ICONS[name] or NEUTRAL)
    D.register(frame, function()
        restyle(rec)
    end)
    faces[button] = rec
    restyle(rec)
    return rec
end

-- After a client call that sets the button's state or alphas.
local function refresh(button)
    local rec = faces[button]
    if rec then
        strip(button)
        paint(rec)
    end
end

local function press(button, down)
    local rec = faces[button]
    if rec then
        rec.pressed = down
        paint(rec)
    end
end

-- The hooks of the option: set once per button, when the option is first on. They do nothing while it is off.
local function hookOwn(button)
    if not SK.Once(state.ownHooked, button) then
        return
    end
    C.guard(SK.Key(AREA) .. ".hook.own", function()
        button:HookScript("OnMouseDown", function(self)
            if ownActive() then
                SK.Run(AREA, press, self, true)
            end
        end)
        button:HookScript("OnMouseUp", function(self)
            if ownActive() then
                SK.Run(AREA, press, self, false)
            end
        end)
        for _, script in ipairs({ "OnEnable", "OnDisable", "OnShow" }) do
            button:HookScript(script, function(self)
                if ownActive() then
                    SK.Run(AREA, refresh, self)
                end
            end)
        end
        return true
    end)
    for _, method in ipairs({ "SetPushed", "SetNormal" }) do
        if type(button[method]) == "function" and type(_G.hooksecurefunc) == "function" then
            SK.Hook(AREA, button, method, function(self)
                if ownActive() then
                    refresh(self)
                end
            end)
        end
    end
    if not state.updateHooked and type(_G.UpdateMicroButtons) == "function" then
        state.updateHooked = true
        SK.Hook(AREA, nil, "UpdateMicroButtons", function()
            if ownActive() then
                for each in pairs(faces) do
                    refresh(each)
                end
            end
        end)
    end
end

local function own(button)
    strip(button)
    local rec = faces[button] or newFace(button)
    hookOwn(button)
    rec.frame:Show()
    restyle(rec)
end

local function disown(button)
    unstrip(button)
    local rec = faces[button]
    if rec then
        rec.pressed = false
        rec.frame:Hide()
    end
end

-- The faces follow the option and the area. Visual calls only, so it needs no wait for the end of combat.
local function skin(cfg)
    local on = type(cfg) == "table" and cfg.micromenuButtons == true and SK.Switch(AREA) ~= nil
    for _, button in ipairs(micro()) do
        if on then
            own(button)
        else
            disown(button)
        end
    end
end

-- Hover -----------------------------------------------------------------------------------------------------------------------

local function onEnter(button)
    local hover = highlight()
    -- with own buttons the highlight sits on the plate, above it
    local rec = ownActive() and faces[button] or nil
    local anchor = rec and rec.frame or button
    hover.fill:ClearAllPoints()
    hover.fill:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, 0)
    hover.fill:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", 0, 0)
    hover.line:ClearAllPoints()
    hover.line:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", 0, 0)
    hover.line:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", 0, 0)
    local parent = target()
    local level = parent:GetFrameLevel() + (rec and 1 or 0)
    if hover.frame:GetParent() ~= parent then
        hover.frame:SetParent(parent)
    end
    hover.frame:SetFrameLevel(level)
    hover.frame:SetScale(Kit.Scale(parent))
    hover.frame:Show()
end

local function onLeave(button)
    if state.hover then
        state.hover.frame:Hide()
    end
    if button and ownActive() then
        refresh(button) -- the client's leave script shows the normal texture again
    end
end

local function hookButtons()
    for _, button in ipairs(micro()) do
        if SK.Once(state.hooked, button) then
            C.guard(SK.Key(AREA) .. ".hook." .. (type(button.GetName) == "function" and button:GetName() or "button"), function()
                button:HookScript("OnEnter", function(self)
                    if SK.Active(AREA) then
                        SK.Run(AREA, onEnter, self)
                    end
                end)
                button:HookScript("OnLeave", function(self)
                    if SK.Active(AREA) then
                        SK.Run(AREA, onLeave, self)
                    end
                end)
                return true
            end)
        end
    end
end

-- The panel follows the option; the client's art behind the buttons only while the panel is there or the buttons are
-- gone from MicroMenu. The panel belongs to MicroMenu at Blizzard's place. The own menu (ActionBars/MicroMenu.lua)
-- gets none: the button frames are taller than their art, so a panel around the holder stands above the buttons,
-- and a flat slab does not suit the buttons' own art.
local function panel(cfg)
    local frame = menu()
    local own = ownHolder()
    if cfg and cfg.micromenuPanel == true and SK.Switch(AREA) and not own then
        if not state.host then
            state.host = Kit.Host(frame, { surface = "panel", pad = PAD, family = true })
        end
        if state.ownHost then
            state.ownHost:Hide()
        end
        if state.host then
            state.host:Show()
        end
    else
        if state.host then
            state.host:Hide()
        end
        if state.ownHost then
            state.ownHost:Hide()
        end
    end
    local hidden = own ~= nil or (cfg and cfg.micromenuPanel == true and SK.Switch(AREA) ~= nil)
    for _, key in ipairs(ART) do
        if hidden then
            Kit.HideArt(frame[key])
        else
            Kit.RestoreArt(frame[key])
        end
    end
end

local function install()
    if not menu() then
        error(ns.L("Dem Client fehlt das Mikromenü.", "The client lacks the micro menu."))
    end
    hookButtons()
end

local function apply(cfg)
    E.AfterCombat("zui_skins_micromenu", function()
        SK.Run(AREA, panel, cfg or SK.Cfg())
    end)
    SK.Run(AREA, function()
        if SK.Switch(AREA) then
            hookButtons() -- a button a later client adds
        end
        skin(cfg or SK.Cfg())
    end)
end

SK.Register(AREA, {
    Install = install,
    Apply = apply,
    Restore = function()
        panel(nil)
        skin(nil)
        onLeave()
    end,
})

-- The panel option: only the panel follows it. Also called by the own micro menu of the action bars when its buttons
-- move: while the skins module is off there is no panel and no highlight, only the art of the empty MicroMenu stays
-- hidden as long as the own menu is on.
function SK.MicroPanel()
    local module = ns.SkinsMod
    if module and module.active == true then
        apply(SK.Cfg())
    else
        E.AfterCombat("zui_skins_micromenu", function()
            SK.Run(AREA, panel, false)
        end)
    end
end
