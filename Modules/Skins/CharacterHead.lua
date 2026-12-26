local ADDON, ns = ...

local C, E, D = ns.C, ns.E, ns.D
local Kit, SK = ns.Kit, ns.Skins

local type, pairs, ipairs, pcall = type, pairs, ipairs, pcall
local floor, format = math.floor, string.format

-- Area "character", the head of the window in two variants (issue #77). A: the compact head as the engine draws it (SK.Window.Shell),
-- nothing added. B ("Signature", only while the visual design family Signature is on): the faction symbol in a quiet frame left of
-- the name, the name left-aligned, under it a line "Level 55 . Class" (the class in its colour) in the place of the client's level line
-- (the client's own text goes by alpha), a short slanted gold edge of the Signature design at the left end of the head, and a fine
-- inner shadow edge on every equipment slot. The head keeps the height of the shared head (Kit.HEAD.height): the right column starts
-- 20 below the top edge of the window with its tabs 4 below that, so a taller head would cover them; the second line therefore stands
-- where the client's level line stands (the strip under the head, 28 to 56, which holds nothing else).
-- The variant is a probe choice (Core/ProbeHead.lua, default B), not a setting. Own frames are made out of combat and never take the
-- mouse; the client's frames are only touched by alpha and by the justification of the title text, both given back. Switching the
-- area off, the variant to A or another design family takes everything back.
local AREA = "character"
local MEDIA = "Interface\\AddOns\\ZenialUI\\Media\\Families\\"
local ACCENT_FILE = MEDIA .. "SlantSignature06.tga"
local FACTION_ATLAS = { Alliance = "UI-HUD-UnitFrame-SmallCircle-Alliance", Horde = "UI-HUD-UnitFrame-SmallCircle-Horde" }
local FACTION_FILE = { Alliance = "Interface\\Timer\\Alliance-Logo", Horde = "Interface\\Timer\\Horde-Logo" }
local MARK, MARK_GAP, MARK_INSET = 20, 6, 3
local ACCENT_W, ACCENT_H, ACCENT_LIFT = 28, 4, 2
local LINE_DROP = 19            -- the client's level line is centred 19 under the bottom of the title row
local FALLBACK_X, FALLBACK_Y = 58, 40
local SHADE_SIZE, SHADE_ALPHA = 3, 0.45
local SEPARATOR = " \194\183 "

local Head = {}
SK.CharacterHead = Head

local own = {
    head = nil,                                 -- own frame on the window: { accent, mark }
    line = nil,                                 -- own frame under the client's level line: { frame, text }
    justify = nil,                              -- { object, value }: the title justification as the client had it
    levelText = nil,                            -- the client's level line that went by alpha
}
local shades = setmetatable({}, { __mode = "k" })   -- slot -> own frame with the shadow edge
local seen = setmetatable({}, { __mode = "k" })     -- slot -> true (the slots the area styled)

local function key(part)
    return SK.Key(AREA) .. ".head." .. part
end

local function characterFrame()
    local frame = _G.CharacterFrame
    return type(frame) == "table" and type(frame.SetAlpha) == "function" and frame or nil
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
    return type(container) == "table" and container.TitleText or nil, type(container) == "table" and container or nil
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

-- Own frames --------------------------------------------------------------------------------------------------------------------

local function repaint()
    local frame = characterFrame()
    if frame and SK.Active(AREA) then
        SK.Run(AREA, Head.Paint, frame)
    end
end

local function defer()
    E.AfterCombat("zui_skins_character_head", repaint)
end

local function makeHead(frame)
    if own.head then
        return true
    end
    if C.inCombat() then
        defer()
        return false
    end
    local head = CreateFrame("Frame", nil, frame)
    head:EnableMouse(false)
    head:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    head:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    head:SetHeight(Kit.HEAD.height)
    head:SetFrameLevel(frame:GetFrameLevel() + 2)
    Kit.Follow(head, frame)
    local accent = head:CreateTexture(nil, "OVERLAY")
    accent:SetPoint("BOTTOMLEFT", head, "BOTTOMLEFT", 0, ACCENT_LIFT)
    accent:SetSize(ACCENT_W, ACCENT_H)
    local mark = CreateFrame("Frame", nil, head)
    mark:EnableMouse(false)
    mark:SetSize(MARK, MARK)
    local _, container = titleText(frame)
    if container then
        mark:SetPoint("RIGHT", container, "LEFT", -MARK_GAP, 0)
    else
        mark:SetPoint("LEFT", head, "LEFT", FALLBACK_X - MARK - MARK_GAP, 0)
    end
    D.panel(mark, { surface = "bg", shadow = false })
    local icon = mark:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("TOPLEFT", mark, "TOPLEFT", MARK_INSET, -MARK_INSET)
    icon:SetPoint("BOTTOMRIGHT", mark, "BOTTOMRIGHT", -MARK_INSET, MARK_INSET)
    own.head = { frame = head, accent = accent, mark = mark, icon = icon }
    return true
end

local function makeLine(frame)
    if own.line then
        return true
    end
    local level = _G.CharacterLevelText
    local parent = type(level) == "table" and type(level.GetParent) == "function" and level:GetParent() or nil
    if type(parent) ~= "table" or type(parent.GetFrameLevel) ~= "function" then
        return false
    end
    if C.inCombat() then
        defer()
        return false
    end
    local holder = CreateFrame("Frame", nil, parent)
    holder:EnableMouse(false)
    holder:SetFrameLevel(parent:GetFrameLevel() + 1)
    local text = D.text(holder, "body", "small")
    text:SetJustifyH("LEFT")
    text:SetWordWrap(false)
    local _, container = titleText(frame)
    if container then
        text:SetPoint("LEFT", container, "BOTTOMLEFT", 0, -LINE_DROP)
    else
        text:SetPoint("LEFT", frame, "TOPLEFT", FALLBACK_X, -FALLBACK_Y)
    end
    own.line = { frame = holder, text = text }
    return true
end

-- Parts of B ---------------------------------------------------------------------------------------------------------------------

-- The name: the client's title text, left-aligned beside the symbol (its justification comes back).
local function paintName(frame)
    local title = titleText(frame)
    if type(title) ~= "table" or type(title.SetJustifyH) ~= "function" then
        return
    end
    if not own.justify then
        local value = type(title.GetJustifyH) == "function" and title:GetJustifyH() or "CENTER"
        own.justify = { object = title, value = type(value) == "string" and value or "CENTER" }
    end
    title:SetJustifyH("LEFT")
end

local function atlasKnown(atlas)
    local get = type(_G.C_Texture) == "table" and _G.C_Texture.GetAtlasInfo
    if type(get) ~= "function" then
        return false
    end
    local ok, info = pcall(get, atlas)
    return ok and info ~= nil
end

-- The faction symbol of the game; another or unknown faction shows none.
local function paintMark()
    local head = own.head
    if not head then
        return
    end
    local _, _, _, faction = facts()
    local shown = false
    if faction and FACTION_ATLAS[faction] then
        local icon = head.icon
        if atlasKnown(FACTION_ATLAS[faction]) then
            icon:SetAtlas(FACTION_ATLAS[faction])
            shown = true
        else
            shown = D.FamilyDecoLoads(icon, FACTION_FILE[faction]) == true
        end
        if shown then
            icon:SetTexCoord(0, 1, 0, 1)
        end
    end
    head.mark:SetShown(shown)
end

-- The slanted edge: the cut of the Signature mark, in the gold of its head line.
local function paintAccent()
    local head = own.head
    if not head then
        return
    end
    local view = Kit.FamilyView()
    local color = view and view.params and view.params.header and view.params.header.color
    local r, g, b = D.color("accent")
    if type(color) == "table" then
        r, g, b = color[1], color[2], color[3]
    end
    head.accent:SetTexture(ACCENT_FILE)
    head.accent:SetVertexColor(r, g, b, 1)
    head.accent:Show()
end

local function refreshLine(level)
    local line = own.line
    if not line then
        return
    end
    local lvl, class, token = facts(level)
    line.text:SetText(lineText(lvl, class, token))
    line.text:SetTextColor(D.color("muted"))
end

-- The second line stands for the client's level line, which goes by alpha (the pet line is not touched).
local function paintLine(frame)
    if not makeLine(frame) then
        return
    end
    local level = _G.CharacterLevelText
    if type(level) == "table" and Kit.HideArt(level) then
        own.levelText = level
    end
    own.line.frame:Show()
    refreshLine()
end

-- The inner shadow edge of an equipment slot: four fine gradients along the inside of its edge, made once per slot.
local EDGES = {
    { "HORIZONTAL", "TOPLEFT", "BOTTOMLEFT", true, true },
    { "HORIZONTAL", "TOPRIGHT", "BOTTOMRIGHT", true, false },
    { "VERTICAL", "TOPLEFT", "TOPRIGHT", false, false },
    { "VERTICAL", "BOTTOMLEFT", "BOTTOMRIGHT", false, true },
}

local function makeShade(slot)
    if type(_G.CreateColor) ~= "function" or type(slot.CreateTexture) ~= "function" then
        return nil
    end
    local frame = CreateFrame("Frame", nil, slot)
    frame:EnableMouse(false)
    frame:SetAllPoints(slot)
    frame:SetFrameLevel(slot:GetFrameLevel() + 2)
    local size = Kit.Px(slot, SHADE_SIZE)
    local dark, clear = _G.CreateColor(0, 0, 0, SHADE_ALPHA), _G.CreateColor(0, 0, 0, 0)
    for _, e in ipairs(EDGES) do
        local t = frame:CreateTexture(nil, "ARTWORK")
        if type(t.SetGradient) ~= "function" then
            break
        end
        t:SetPoint(e[2], frame, e[2], 0, 0)
        t:SetPoint(e[3], frame, e[3], 0, 0)
        if e[1] == "HORIZONTAL" then
            t:SetWidth(size)
        else
            t:SetHeight(size)
        end
        t:SetColorTexture(1, 1, 1, 1)
        if e[5] then
            t:SetGradient(e[1], dark, clear)
        else
            t:SetGradient(e[1], clear, dark)
        end
    end
    return frame
end

-- B puts the edge on a slot, any other head takes it off.
function Head.Slot(slot)
    if type(slot) ~= "table" then
        return
    end
    seen[slot] = true
    local frame = shades[slot]
    if Head.Mode() == "B" then
        if not frame then
            if C.inCombat() then
                defer()
                return
            end
            frame = makeShade(slot)
            shades[slot] = frame
        end
        if frame then
            frame:Show()
        end
    elseif frame then
        frame:Hide()
    end
end

-- Off ---------------------------------------------------------------------------------------------------------------------------

local function unpaint()
    if own.head then
        own.head.frame:Hide()
    end
    if own.line then
        own.line.frame:Hide()
    end
    if own.levelText then
        Kit.RestoreArt(own.levelText)
        own.levelText = nil
    end
    local saved = own.justify
    if saved then
        own.justify = nil
        if type(saved.object.SetJustifyH) == "function" then
            saved.object:SetJustifyH(saved.value)
        end
    end
    for _, frame in pairs(shades) do
        frame:Hide()
    end
end

-- The head of the variant that is on (called with the window painted, on a change of the variant or the design family).
function Head.Paint(frame)
    if Head.Mode() ~= "B" then
        unpaint()
        for slot in pairs(seen) do
            Head.Slot(slot)
        end
        return
    end
    C.guard(key("frames"), makeHead, frame)
    if own.head then
        own.head.frame:Show()
    end
    C.guard(key("name"), paintName, frame)
    C.guard(key("mark"), paintMark)
    C.guard(key("accent"), paintAccent)
    C.guard(key("line"), paintLine, frame)
    for slot in pairs(seen) do
        C.guard(key("shade"), Head.Slot, slot)
    end
end

function Head.Restore()
    unpaint()
end

-- Events ------------------------------------------------------------------------------------------------------------------------

local function active()
    return SK.Active(AREA) and Head.Mode() == "B" and own.line ~= nil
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

local function onWorld()
    local frame = characterFrame()
    if frame and SK.Active(AREA) then
        SK.Run(AREA, Head.Paint, frame)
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
