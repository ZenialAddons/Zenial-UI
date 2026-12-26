local ADDON, ns = ...

local C, E, D = ns.C, ns.E, ns.D
local Kit, SK = ns.Kit, ns.Skins

local type, pairs, ipairs, pcall = type, pairs, ipairs, pcall
local floor, format = math.floor, string.format

-- Area "character", the head of the window in two variants (issue #77). A: the compact head as the engine draws it (SK.Window.Shell),
-- nothing added. B ("Signature", only while the visual design family Signature is on): the identity head of the window engine
-- (SK.Window.Head) on a plate without a title bar: the faction symbol in a metal frame, the title of the client left-aligned beside
-- it, under it a line "Level 55 . Class" (the class in its colour) in the place of the client's level line (the client's own text goes
-- by alpha), and the gold rule of the Signature head over the left column only: to the groove between the wells, with the stats
-- column collapsed to the right edge of the wide well (two prepared rules, only shown or hidden). The client hides its level line on
-- the list pages (reputation, skills, currencies, statistics); the own line follows it, symbol, title and rule stay.
-- The variant is a probe choice (Core/ProbeHead.lua, default B), not a setting. Own frames are made out of combat and never take the
-- mouse; the client's frames are only touched by alpha (the level line) and by the engine's move of the title, all given back with
-- SK.Window.Restore (Character.lua does it when the head changes). Switching the area off gives everything back.
local AREA = "character"
local Window = SK.Window
local M = Window.METRICS
local FACTION_ATLAS = { Alliance = "UI-HUD-UnitFrame-SmallCircle-Alliance", Horde = "UI-HUD-UnitFrame-SmallCircle-Horde" }
local FACTION_FILE = { Alliance = "Interface\\Timer\\Alliance-Logo", Horde = "Interface\\Timer\\Horde-Logo" }
local RULE_LIFT = M.head + 4 - M.ruleY  -- the rule lies this far above the top edge of the left well (the well starts at head + 4)
local SEPARATOR = " \194\183 "
local VISIBLE_HOOKS = { "Show", "Hide", "SetShown" }

local Head = {}
SK.CharacterHead = Head

local own = {
    handle = nil,                               -- the engine's head (Window.Head)
    wide = nil,                                 -- the rule for the collapsed stats column (Window.Rule)
    levelText = nil,                            -- the client's level line that went by alpha
    hooked = false,                             -- the visibility hooks of the level line are set
    wells = nil,                                -- the anchor frames of the last paint { open, wide }
}

local function key(part)
    return SK.Key(AREA) .. ".head." .. part
end

-- Which head is on: B needs the choice B and the Signature family; everything else is the head as it was.
function Head.Mode()
    local probe = ns.ProbeHead
    if probe and probe.Variant() == "A" then
        return "A"
    end
    local view = Kit.FamilyView()
    return view and view.family == "signature" and "B" or "A"
end

local function titleText(frame)
    local container = frame.TitleContainer
    return type(container) == "table" and container.TitleText or nil
end

-- Facts from the game, read when drawn (never remembered): level, class name and token, faction token.
local function facts(level)
    local function call(name)
        local fn = _G[name]
        if type(fn) == "function" then
            local ok, a, b = pcall(fn, "player")
            if ok then
                return C.plain(a), C.plain(b)
            end
        end
    end
    if type(level) ~= "number" then
        level = call("UnitLevel")
    end
    local class, token = call("UnitClass")
    local faction = call("UnitFactionGroup")
    return type(level) == "number" and level or nil, type(class) == "string" and class or nil,
        type(token) == "string" and token or nil, type(faction) == "string" and faction or nil
end

local function lineText(level, class, token)
    local text = ""
    if level and level > 0 then
        local word = C.plain(_G.LEVEL)
        text = (type(word) == "string" and word ~= "" and (word .. " ") or "") .. level
    end
    if class then
        local r, g, b = D.classColor(token)
        local colored = format("|cff%02x%02x%02x%s|r", floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5), class)
        text = text ~= "" and (text .. SEPARATOR .. colored) or colored
    end
    return text
end

local function defer()
    E.AfterCombat("zui_skins_character_head", function()
        if SK.Active(AREA) and type(SK.CharacterHeadChanged) == "function" then
            SK.CharacterHeadChanged()
        end
    end)
end

-- Parts of B ---------------------------------------------------------------------------------------------------------------------

local function atlasKnown(atlas)
    local get = type(_G.C_Texture) == "table" and _G.C_Texture.GetAtlasInfo
    if type(get) ~= "function" then
        return false
    end
    local ok, info = pcall(get, atlas)
    return ok and info ~= nil
end

-- The faction symbol of the game (an atlas, else the logo file); another or unknown faction shows none.
local function paintMark(handle)
    local _, _, _, faction = facts()
    local shown = false
    if faction and FACTION_ATLAS[faction] then
        if atlasKnown(FACTION_ATLAS[faction]) then
            handle.SetMark({ atlas = FACTION_ATLAS[faction] })
            shown = true
        else
            shown = D.FamilyDecoLoads(handle.symbol, FACTION_FILE[faction]) == true
            if shown then
                handle.symbol:SetTexCoord(0, 1, 0, 1)
                handle.symbol:Show()
            end
        end
    end
    if not shown then
        handle.SetMark(nil)
    end
    handle.markHost:SetShown(shown)
end

-- Does the client show its level line? It hides it on the list pages (it is a region of the doll page).
local function levelShown()
    local level = _G.CharacterLevelText
    if type(level) ~= "table" then
        return true
    end
    local fn = type(level.IsVisible) == "function" and level.IsVisible or level.IsShown
    if type(fn) ~= "function" then
        return true
    end
    local ok, value = pcall(fn, level)
    return not ok or value ~= false
end

local function syncSub()
    if own.handle and Head.Mode() == "B" then
        own.handle.sub:SetShown(levelShown())
    end
end

local function hookLevel()
    if own.hooked then
        return
    end
    own.hooked = true
    for _, target in ipairs({ _G.CharacterLevelText, _G.PaperDollFrame }) do
        if type(target) == "table" then
            for _, name in ipairs(VISIBLE_HOOKS) do
                if type(target[name]) == "function" then
                    SK.Hook(AREA, target, name, syncSub)
                end
            end
        end
    end
    if type(_G.CharacterFrame_ShowSubFrame) == "function" then
        SK.Hook(AREA, nil, "CharacterFrame_ShowSubFrame", syncSub)
    end
end

local function refreshLine(level)
    local handle = own.handle
    if not handle then
        return
    end
    local lvl, class, token = facts(level)
    handle.SetSub(lineText(lvl, class, token)) -- the muted colour; the class carries its own
    syncSub()
end

-- The level line of the client goes by alpha while B is on (the pet line is not touched).
local function hideLevel()
    local level = _G.CharacterLevelText
    if type(level) == "table" and Kit.HideArt(level) then
        own.levelText = level
    end
end

-- Off ---------------------------------------------------------------------------------------------------------------------------

local function unpaint()
    if own.levelText then
        Kit.RestoreArt(own.levelText)
        own.levelText = nil
    end
    if own.handle then
        own.handle.host:Hide()
    end
    if own.wide then
        own.wide:Hide()
    end
end

-- The head of the variant that is on (called with the window painted, on a change of the variant or the design family).
-- `wells`: the frames of the left well { open, wide } the rule of the head ends on; without them the rule runs over the full width.
function Head.Paint(frame, wells)
    own.wells = wells
    if Head.Mode() ~= "B" then
        unpaint()
        return
    end
    local title = titleText(frame)
    local right = wells and wells.open and { wells.open, "TOPRIGHT", -M.markX, RULE_LIFT } or nil
    local handle = Window.Head(frame, { title = title, rule = right and "column" or "full", right = right, level = 1 })
    if not handle then
        defer() -- in combat nothing is made; the frames come after it
        return
    end
    own.handle = handle
    C.guard(key("mark"), paintMark, handle)
    if wells and wells.wide then
        own.wide = Window.Rule(frame, { key = "headwide", kind = "accent", level = 1,
            from = { frame, "TOPLEFT", M.markX, -M.ruleY }, to = { wells.wide, "TOPRIGHT", -M.markX, RULE_LIFT } }) or own.wide
    end
    C.guard(key("level"), hideLevel)
    C.guard(key("hook"), hookLevel)
    C.guard(key("line"), refreshLine)
end

-- The column is collapsed (the wide rule shows) or open (the rule of the head ends at the groove): Show and Hide only.
function Head.Columns(collapsed)
    if not own.handle or Head.Mode() ~= "B" then
        return
    end
    if own.wide then
        own.handle.rule:SetShown(not collapsed)
        own.wide:SetShown(collapsed == true)
    end
end

function Head.Restore()
    unpaint()
end

-- Events ------------------------------------------------------------------------------------------------------------------------

local function active()
    return SK.Active(AREA) and Head.Mode() == "B" and own.handle ~= nil
end

local function onLevelUp(_, level)
    if active() then
        C.guard(key("line"), refreshLine, type(level) == "number" and level or nil)
    end
end

local function onName(_, unit)
    if unit == "player" and active() then
        C.guard(key("line"), refreshLine)
    end
end

-- The whole window is painted again (a design change can change the head of the plate).
local function onWorld()
    if SK.Active(AREA) and type(SK.CharacterHeadChanged) == "function" then
        SK.CharacterHeadChanged()
    end
end

function Head.Listen(on)
    if on then
        E.On("PLAYER_LEVEL_UP", onLevelUp, "skins")
        E.On("UNIT_NAME_UPDATE", onName, "skins")
        E.On("PLAYER_ENTERING_WORLD", onWorld, "skins")
        E.On("ZUI_THEME_CHANGED", onWorld, "skins")
    else
        E.Off("PLAYER_LEVEL_UP", onLevelUp)
        E.Off("UNIT_NAME_UPDATE", onName)
        E.Off("PLAYER_ENTERING_WORLD", onWorld)
        E.Off("ZUI_THEME_CHANGED", onWorld)
    end
end
