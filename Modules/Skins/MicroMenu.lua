local ADDON, ns = ...

local C, E, D = ns.C, ns.E, ns.D
local Kit, SK = ns.Kit, ns.Skins

local type, ipairs = type, ipairs

-- Area "micromenu": a ZenialUI panel behind the row of micro buttons and an accent highlight under the button the
-- mouse is on. The menu and its buttons are an Edit Mode system: they keep their positions, their order, their size and
-- their state; the panel and the highlight are own frames and textures of the menu that anchor to it. The client's
-- camelot art behind the buttons (MicroMenu.BorderArt and BackgroundArt, Camelot/MainMenuBarMicroMenu.xml) becomes
-- transparent while the panel is on. With the own micro menu of the action bars (Modules/ActionBars/MicroMenu.lua) the buttons
-- hang below its holder: highlight and panel then sit on the holder, and the art around the empty MicroMenu stays hidden.
local AREA = "micromenu"

-- Camelot/MicroMenuContainerOverrides.lua (GenerateButtonInfos): the buttons of the menu
local BUTTONS = { "CharacterMicroButton", "ProfessionMicroButton", "SpellbookMicroButton", "TalentMicroButton",
    "LegacyMicroButton", "QuestLogMicroButton", "HousingMicroButton", "GuildMicroButton", "LFDMicroButton",
    "CollectionsMicroButton", "EJMicroButton", "HelpMicroButton", "StoreMicroButton", "MainMenuMicroButton" }
local ART = { "BorderArt", "BackgroundArt" }
local PAD = 6

local state = { hooked = setmetatable({}, { __mode = "k" }) }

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

local function onEnter(button)
    local hover = highlight()
    hover.fill:ClearAllPoints()
    hover.fill:SetPoint("TOPLEFT", button, "TOPLEFT", 0, 0)
    hover.fill:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 0, 0)
    hover.line:ClearAllPoints()
    hover.line:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 0, 0)
    hover.line:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 0, 0)
    local parent = target()
    if hover.frame:GetParent() ~= parent then
        hover.frame:SetParent(parent)
        hover.frame:SetFrameLevel(parent:GetFrameLevel())
    end
    hover.frame:SetScale(Kit.Scale(parent))
    hover.frame:Show()
end

local function onLeave()
    if state.hover then
        state.hover.frame:Hide()
    end
end

local function hookButtons()
    for _, name in ipairs(BUTTONS) do
        local button = _G[name]
        if type(button) == "table" and type(button.HookScript) == "function" and SK.Once(state.hooked, button) then
            C.guard(SK.Key(AREA) .. ".hook." .. name, function()
                button:HookScript("OnEnter", function(self)
                    if SK.Active(AREA) then
                        SK.Run(AREA, onEnter, self)
                    end
                end)
                button:HookScript("OnLeave", function()
                    if SK.Active(AREA) then
                        SK.Run(AREA, onLeave)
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
            state.host = Kit.Host(frame, { surface = "panel", pad = PAD })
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
end

SK.Register(AREA, {
    Install = install,
    Apply = apply,
    Restore = function()
        panel(nil)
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
