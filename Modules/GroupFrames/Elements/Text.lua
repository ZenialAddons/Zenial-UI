local ADDON, ns = ...

local D, UF = ns.D, ns.UF
local GF = ns.GroupFrames
local Text = UF.Text

local UnitName = UnitName

-- The text of a group frame. Modes (`text`): name; name-deficit (the name, and the missing health below it when it
-- is not full); deficit; percent; none. The missing health and the percentage come from the library's formatter
-- (UnitHealthMissing / UnitHealthPercent through AbbreviateNumbers and SetFormattedText, a zero hidden by alpha), so
-- secret health never meets Lua arithmetic. A name is cut by the width of its text (fixed width, word wrap off), never
-- by measuring. Dead, ghost and offline units show their word (Elements/Status.lua) and a dimmed name.

local MODES = { name = true, ["name-deficit"] = true, deficit = true, percent = true, none = true }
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

-- What the top line shows right now: "name", "deficit", "percent" or nil.
local function mainKind(frame)
    local m = frame.zuiTextMode
    if m == "none" then
        return nil
    end
    if frame.zuiState or m == "name" or m == "name-deficit" then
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
    if kind == "name" then
        if fake then
            fs:SetText(fake.name or "")
        else
            fs:SetText((UnitName(frame.unit)) or "")
        end
    elseif fake then
        fs:SetText(Text.Plain(kind, fake.health, 50000))
    else
        Text.Health(kind)(fs, frame.unit)
    end
end

local function renderSub(frame)
    local fs, fake = frame.zuiSub, frame.zuiPreview
    if fake then
        fs:SetText(Text.Plain("deficit", fake.health, 50000))
    else
        Text.Health("deficit")(fs, frame.unit)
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
    local showSub = frame.zuiTextMode == "name-deficit" and twoLine and not state and not icon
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
        local shift = inset / 2
        local main, sub = frame.zuiMain, frame.zuiSub
        main:ClearAllPoints()
        if frame.zuiTwoLine then
            main:SetPoint("TOP", hb, "TOP", shift, -2)
        else
            main:SetPoint("CENTER", hb, "CENTER", shift, 0)
        end
        main:SetWidth(width)
        sub:ClearAllPoints()
        sub:SetPoint("BOTTOM", hb, "BOTTOM", shift, 2)
        sub:SetWidth(width)
    end,

    Preview = function(frame)
        GF.SyncText(frame)
    end,
})
