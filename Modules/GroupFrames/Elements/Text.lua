local ADDON, ns = ...

local C, D, UF = ns.C, ns.D, ns.UF
local GF = ns.GroupFrames
local Text = UF.Text

local secret = C.secret
local byte, sub, floor = string.byte, string.sub, math.floor

-- The text of a group frame. Modes (`text`): name; name-deficit (the name, and the missing health below it when it
-- is not full); deficit; percent; none. The missing health and the percentage come from the library's formatter
-- (UnitHealthMissing / UnitHealthPercent through AbbreviateNumbers and SetFormattedText, a zero hidden by alpha), so
-- secret health never meets Lua arithmetic. A name is cut by the width of its text (fixed width, word wrap off), never
-- by measuring; a readable name that is longer than the box holds is shortened to whole characters first, so a narrow
-- raid cell shows "Thessa" and not the client's "Th...". Dead, ghost and offline units show their word
-- (Elements/Status.lua) and a dimmed name.

local MODES = { name = true, ["name-deficit"] = true, ["name-percent"] = true, deficit = true, percent = true,
    none = true }
-- the modes with a second line under the name, and what that line shows
local SUB = { ["name-deficit"] = "deficit", ["name-percent"] = "percent" }
local NAME_ONLY = { "UNIT_NAME_UPDATE" }
local WITH_HEALTH = { "UNIT_NAME_UPDATE", "UNIT_HEALTH", "UNIT_MAXHEALTH" }
local NO_EVENTS = {}

local function mode(frame)
    local m = frame.zuiGS.text
    return MODES[m] and m or "name"
end

local function paint(frame, key, fs, color)
    if frame[key] ~= color then
        frame[key] = color
        fs:SetTextColor(D.color(color))
    end
end

-- Average width of a glyph of the name font, as a share of the font size (Noto Sans semibold, mixed case).
local GLYPH = 0.58

-- The first `chars` characters of a UTF-8 string. Names of group members are readable; a secret one is not touched.
local function cut(name, chars)
    if secret(name) or type(name) ~= "string" or not chars or #name <= chars then
        return name
    end
    local n, i, len = 0, 1, #name
    while i <= len do
        if n == chars then
            return sub(name, 1, i - 1)
        end
        local b = byte(name, i)
        i = i + (b < 0x80 and 1 or b < 0xE0 and 2 or b < 0xF0 and 3 or 4)
        n = n + 1
    end
    return name
end

-- What the top line shows right now: "name", "deficit", "percent" or nil.
local function mainKind(frame)
    local m = frame.zuiTextMode
    if m == "none" then
        return nil
    end
    if frame.zuiState or m == "name" or SUB[m] then
        return "name"
    end
    return m
end

local function renderMain(frame)
    local kind, fs = frame.zuiMainKind, frame.zuiMain
    if kind == nil then
        return
    end
    local fake = frame.zuiPreview
    if not fake and frame.unit == nil then
        -- a button the secure header has just created: no unit yet, the first update after Retarget fills the line
        return
    end
    if kind == "name" then
        if fake then
            fs:SetText(cut(fake.name or "", frame.zuiNameChars))
        else
            local plain = C.FullName(frame.unit)
            if plain then
                fs:SetText(cut(plain, frame.zuiNameChars))
            else
                C.SetUnitName(fs, frame.unit)
            end
        end
    elseif fake then
        fs:SetText(Text.Plain(kind, fake.health, 50000))
    else
        Text.Health(kind)(fs, frame.unit)
    end
end

local function renderSub(frame)
    local fs, fake = frame.zuiSub, frame.zuiPreview
    if not fake and frame.unit == nil then
        return
    end
    local kind = SUB[frame.zuiTextMode] or "deficit"
    if fake then
        fs:SetText(Text.Plain(kind, fake.health, 50000))
    else
        Text.Health(kind)(fs, frame.unit)
    end
end

-- Brings visibility, colour and content in line with the state, the centre icon and the mode. Called by a full update
-- and by the status element when the state or the centre icon changes.
function GF.SyncText(frame)
    local main, sub = frame.zuiMain, frame.zuiSub
    if not main then
        return
    end
    local kind = mainKind(frame)
    local twoLine = frame.zuiTwoLine
    local state, icon = frame.zuiState, frame.zuiCentreOn
    local showMain = kind ~= nil and not (not twoLine and (icon or state))
    -- the head row of a family plate holds the second text on the right, whatever the height of the frame
    local showSub = SUB[frame.zuiTextMode] ~= nil and (twoLine or frame.zuiHeadRow == true) and not state and not icon
    if kind ~= frame.zuiMainKind then
        frame.zuiMainKind = kind
        main:SetAlpha(1)
    end
    main:SetShown(showMain)
    sub:SetShown(showSub)
    paint(frame, "zuiMainRGB", main, state and "muted" or "text")
    if showMain then
        renderMain(frame)
    end
    if showSub then
        renderSub(frame)
    end
end

local function updateName(frame)
    if frame.zuiMainKind == "name" and frame.zuiMain:IsShown() then
        renderMain(frame)
    end
end

-- Health events: only the deficit and percent texts follow them.
local function updateValue(frame)
    if frame.zuiState then
        return
    end
    local kind = frame.zuiMainKind
    if (kind == "deficit" or kind == "percent") and frame.zuiMain:IsShown() then
        renderMain(frame)
    end
    if frame.zuiSub:IsShown() then
        renderSub(frame)
    end
end

UF.Element("grouptext", {
    events = function(frame)
        local m = frame.zuiGS.text
        if m == "none" then
            return NO_EVENTS
        end
        return (m == "name") and NAME_ONLY or WITH_HEALTH
    end,
    on = { UNIT_NAME_UPDATE = updateName, UNIT_HEALTH = updateValue, UNIT_MAXHEALTH = updateValue },
    Update = function(frame)
        GF.SyncText(frame)
    end,

    Create = function(frame)
        local layer = UF.TextLayer(frame)
        frame.zuiMain = D.text(layer, "strong", "small", "theme")
        frame.zuiSub = D.text(layer, "number", "tiny", "theme")
        for _, fs in ipairs({ frame.zuiMain, frame.zuiSub }) do
            fs:SetWordWrap(false)
            fs:SetJustifyH("CENTER")
        end
    end,

    Style = function(frame)
        frame.zuiTextMode = mode(frame)
        frame.zuiTwoLine = frame.zuiH >= 34
        frame.zuiMainKind, frame.zuiMainRGB = nil, nil
        frame.zuiSub:SetTextColor(D.color("muted"))
    end,

    Layout = function(frame)
        local geo, hb = frame.zuiGeo, frame.zuiHealth
        local inset = frame.zuiMarkInset or 0
        local width = math.max(geo.barWidth - inset - 6, 16)
        local shift = frame.zuiMarkShift or 0
        local main, sub = frame.zuiMain, frame.zuiSub
        local _, size = main:GetFont()
        local head = frame.zuiHeadRow == true and geo.header or 0
        if head > 0 then
            -- head row of the family plate: the name on the left, the second text on the right, above the health bar
            local room = math.max(geo.barWidth - 8 - inset, 16)
            width = math.floor(room * (SUB[frame.zuiTextMode] and 0.62 or 1))
        end
        frame.zuiNameChars = math.max(3, floor(width / ((type(size) == "number" and size > 0 and size or 11) * GLYPH)))
        main:ClearAllPoints()
        sub:ClearAllPoints()
        if head > 0 then
            local left = geo.barLeft + 4 + inset
            main:SetPoint("TOPLEFT", frame, "TOPLEFT", left, -geo.inset)
            main:SetSize(width, head)
            main:SetJustifyH("LEFT")
            main:SetJustifyV("MIDDLE")
            sub:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -(geo.barRight + 4), -geo.inset)
            sub:SetSize(math.max(frame.zuiW - geo.barLeft - geo.barRight - 8 - inset - width, 12), head)
            sub:SetJustifyH("RIGHT")
            sub:SetJustifyV("MIDDLE")
        else
            main:SetJustifyH("CENTER")
            sub:SetJustifyH("CENTER")
            main:SetHeight(0)
            sub:SetHeight(0)
        end
        if frame.zuiHeadSeen ~= (head > 0) then
            frame.zuiHeadSeen = head > 0
            GF.SyncText(frame)
        end
        if head > 0 then
            return
        end
        if frame.zuiTwoLine then
            main:SetPoint("TOP", hb, "TOP", shift, -2)
        else
            main:SetPoint("CENTER", hb, "CENTER", shift, 0)
        end
        main:SetWidth(width)
        sub:SetPoint("BOTTOM", hb, "BOTTOM", shift, 2)
        sub:SetWidth(width)
    end,

    Preview = function(frame)
        GF.SyncText(frame)
    end,
})
