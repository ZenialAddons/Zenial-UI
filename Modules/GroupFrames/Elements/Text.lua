local ADDON, ns = ...

local C, D, UF = ns.C, ns.D, ns.UF
local GF = ns.GroupFrames
local Text = UF.Text

local secret = C.secret
local byte, sub, floor = string.byte, string.sub, math.floor

-- The text of a group frame. Modes (`text`): name; name-deficit (the name, and the missing health below it when it
-- is not full); deficit; percent; health-percent (health and percentage in one line); name-health-percent; none. The missing health and the percentage come from the library's formatter
-- (UnitHealthMissing / UnitHealth / UnitHealthPercent through AbbreviateNumbers and SetFormattedText, a zero hidden by alpha), so
-- secret health never meets Lua arithmetic. A name is cut by the width of its text (fixed width, word wrap off), never
-- by measuring; a readable name that is longer than the box holds is shortened to whole characters first, so a narrow
-- raid cell shows "Thessa" and not the client's "Th...". Dead, ghost and offline units show their word
-- (Elements/Status.lua) and a dimmed name.

-- A frame with the silhouette of a design family (Style.lua, frame.zuiIdBox) puts the name in the box `name` of its recipe (on the zone,
-- cut at the width of that box and before the value when both share a row), the second text and a text that shows the value alone in
-- the box `value`. A recipe without those boxes (the smallest raid frames) keeps the layout below inside the health bar.
local MODES = { name = true, ["name-deficit"] = true, ["name-percent"] = true, ["health-percent"] = true,
    ["name-health-percent"] = true, deficit = true, percent = true, none = true }
-- the modes with a second line under the name, and what that line shows
local SUB = { ["name-deficit"] = "deficit", ["name-percent"] = "percent", ["name-health-percent"] = "current-percent" }
-- the mode that shows a value alone on the top line, and the format of the library it uses
local VALUE_KIND = { ["health-percent"] = "current-percent" }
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

-- The ink of the light name zone (frame.zuiIdInk, set by the identity layout): the name keeps it in every state. A dead or offline
-- member shows through the alpha of the zone and of the name together, not through a grey name on a light band.
local INK = "ink"
local DIM = 0.55
local ZONE_TEX = { "Zone", "Zone1", "Zone2", "Zone3" }
local function dimZone(frame, a)
    local deco = frame.zuiIdPaintDeco
    local tex = deco and deco.tex
    if tex then
        for i = 1, #ZONE_TEX do
            local t = tex[ZONE_TEX[i]]
            if t then
                t:SetAlpha(a)
            end
        end
    end
end

local function paintMain(frame, main, state)
    if frame.zuiIdMainFixed then
        return
    end
    local ink = frame.zuiIdInk
    if ink and frame.zuiMainKind == "name" then
        if frame.zuiMainRGB ~= INK then
            frame.zuiMainRGB = INK
            main:SetTextColor(ink[1], ink[2], ink[3])
        end
        local a = state and DIM or 1
        main:SetAlpha(a)
        dimZone(frame, a)
        frame.zuiZoneDim = state and true or nil
    else
        if frame.zuiZoneDim then
            frame.zuiZoneDim = nil
            dimZone(frame, 1)
        end
        paint(frame, "zuiMainRGB", main, state and "muted" or "text")
    end
end

-- Average width of a glyph of the name font, as a share of the font size (Noto Sans semibold, mixed case).
local GLYPH = 0.58
-- Widest case of three letters (capital W and M), as a share of the font size, and the smallest name size of a recipe without a name box.
local WIDE = 0.78
local NAME_CHARS, NAME_MIN = 4, 8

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
    return VALUE_KIND[m] or m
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

local WORDS = { offline = Text.WORD_OFFLINE, dead = Text.WORD_DEAD, ghost = Text.WORD_GHOST }

-- The size of the second text in a readout box: the one that fits the widest value, or the smaller one that fits the word of a state.
local function subSize(frame, forWord)
    local want = forWord and frame.zuiSubWordSize or frame.zuiSubValueSize
    if want and frame.zuiSubSizeNow ~= want then
        frame.zuiSubSizeNow = want
        D.font(frame.zuiSub, "number", want, "theme")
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
    local room = frame.zuiIdBoxed == true and frame.zuiIdSub == true or (frame.zuiIdBoxed ~= true and (twoLine or frame.zuiHeadRow == true))
    local showSub = SUB[frame.zuiTextMode] ~= nil and room and not state and not icon
    -- a readout box (tactical) that would stay empty shows the word of the state
    local word = state and frame.zuiIdReadout == true and WORDS[state] or nil
    if word then
        showSub = true
    end
    if kind ~= frame.zuiMainKind then
        frame.zuiMainKind = kind
        main:SetAlpha(1)
    end
    main:SetShown(showMain)
    sub:SetShown(showSub)
    paintMain(frame, main, state)
    if showMain then
        renderMain(frame)
    end
    if word then
        subSize(frame, true)
        sub:SetText(word)
    elseif showSub then
        subSize(frame, false)
        renderSub(frame)
    end
    if GF.SyncWord then
        GF.SyncWord(frame)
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
    if (kind == "deficit" or kind == "percent" or kind == "current-percent") and frame.zuiMain:IsShown() then
        renderMain(frame)
    end
    if frame.zuiSub:IsShown() then
        renderSub(frame)
    end
end

local SWAP_READOUT = { 0.902, 1, 0.957 }
local WIDEST = "-99.9K"
local WORD_TEXTS = { Text.WORD_OFFLINE, Text.WORD_DEAD, Text.WORD_GHOST }
local MIN_SIZE = 6
local probe

-- The largest size up to `cap` at which the widest value text is not wider than `w`.
local function fitSize(w, cap, texts)
    if not probe then
        probe = UIParent:CreateFontString(nil, "OVERLAY")
        probe:SetWordWrap(false)
    end
    local size = floor(cap)
    while size > MIN_SIZE do
        D.font(probe, "number", size, "theme")
        local fits = true
        for i = 1, texts and #texts or 1 do
            probe:SetText(texts and texts[i] or WIDEST)
            if probe:GetStringWidth() > w then
                fits = false
                break
            end
        end
        if fits then
            break
        end
        size = size - 1
    end
    return math.max(size, MIN_SIZE)
end

-- The texts in the boxes of the recipe. False: this recipe has no box for them, the layout of the health bar applies.
local function layoutIdentity(frame)
    local art, box = frame.zuiIdArt, frame.zuiIdBox
    local main, sub = frame.zuiMain, frame.zuiSub
    local nb, vb = box.name, box.value
    local spec = art.name
    frame.zuiNameSize = nil -- the size of the layout without a name box is set again if it applies
    local m = frame.zuiTextMode
    local named = m == "name" or SUB[m] ~= nil
    -- the box of the main text: the name, or the value alone; without a value box the name box shows it
    local mb = (named or not vb.shown) and nb or vb
    if not mb.shown then
        if frame.zuiIdBoxed then
            frame.zuiIdBoxed, frame.zuiIdSub, frame.zuiIdInk, frame.zuiIdMainFixed, frame.zuiIdReadout = nil, nil, nil, nil, nil
            D.font(main, "strong", "small", "theme")
            frame.zuiMainRGB = nil
            sub:SetTextColor(D.color("muted"))
        end
        return false
    end
    local readout = art.value and art.value.readout ~= nil
    local valueBox = mb == vb
    -- the ink of the light zone: only while the zone is drawn (the name is on, Style.lua) and the name stands on it
    local ink = (not valueBox and spec and spec.zone and spec.ink and frame.zuiNameOn and box.zone.shown) and spec.ink or nil
    local changed = frame.zuiIdInk ~= ink or frame.zuiIdBoxed ~= true
    frame.zuiIdBoxed, frame.zuiIdInk = true, ink
    if changed then
        frame.zuiMainRGB = nil
    end
    frame.zuiIdSub = SUB[m] ~= nil and vb.shown == true
    frame.zuiIdMainFixed = (valueBox and readout) or nil
    frame.zuiIdReadout = (readout and vb.shown and not valueBox) or nil
    -- the name font: the ink goes without the outline of the theme (it belongs to light letters)
    local outline = ink and "none" or "theme"
    if valueBox and readout then
        D.font(main, "number", fitSize(vb.w, math.min(vb.h, D.type.small)), "theme")
        main:SetTextColor(SWAP_READOUT[1], SWAP_READOUT[2], SWAP_READOUT[3])
    else
        -- the size of the name fits the zone (or the box) once, here: at most the height minus 2 px, the size of the theme as the limit
        local room = (not valueBox and ink and box.zone.h) or mb.h
        D.font(main, valueBox and "number" or "strong", math.max(MIN_SIZE, math.min(D.type.small, room - 2)), outline)
    end
    main:SetWordWrap(false)
    local _, size = main:GetFont()
    size = (type(size) == "number" and size > 0) and size or 11
    -- the name stops before the value when both stand in one row
    local left, right = mb.l, mb.l + mb.w
    if not valueBox and frame.zuiIdSub and vb.t < mb.t + mb.h and vb.t + vb.h > mb.t and vb.l > mb.l and vb.l < right then
        right = vb.l
    end
    local width = math.max(right - left, 1)
    frame.zuiNameChars = math.max(3, floor(width / (size * GLYPH)))
    main:ClearAllPoints()
    main:SetPoint("TOPLEFT", frame, "TOPLEFT", left, -mb.t)
    main:SetSize(width, mb.h)
    local justify = valueBox and (art.value.justify or "RIGHT") or (spec and spec.justify or "LEFT")
    main:SetJustifyH(justify)
    main:SetJustifyV("MIDDLE")
    sub:ClearAllPoints()
    frame.zuiSubSizeNow = nil
    if frame.zuiIdSub or frame.zuiIdReadout then
        sub:SetPoint("TOPLEFT", frame, "TOPLEFT", vb.l, -vb.t)
        sub:SetSize(vb.w, vb.h)
        sub:SetJustifyH(art.value.justify or "RIGHT")
        sub:SetJustifyV("MIDDLE")
        if readout then
            local cap = math.min(vb.h, D.type.small)
            frame.zuiSubValueSize = fitSize(vb.w, cap)
            frame.zuiSubWordSize = math.min(frame.zuiSubValueSize, fitSize(vb.w, cap, WORD_TEXTS))
            subSize(frame, false)
            sub:SetTextColor(SWAP_READOUT[1], SWAP_READOUT[2], SWAP_READOUT[3])
        else
            D.font(sub, "number", "tiny", "theme")
            sub:SetTextColor(D.color("muted"))
        end
    end
    GF.SyncText(frame)
    return true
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
        if geo.identity and frame.zuiIdBox then
            if layoutIdentity(frame) then
                return
            end
        elseif frame.zuiIdBoxed then
            frame.zuiIdBoxed, frame.zuiIdSub, frame.zuiIdInk, frame.zuiIdMainFixed, frame.zuiIdReadout = nil, nil, nil, nil, nil
            D.font(frame.zuiMain, "strong", "small", "theme")
            frame.zuiMainRGB = nil
            frame.zuiSub:SetTextColor(D.color("muted"))
        end
        if geo.identity and frame.zuiTwoLine and frame.zuiH - geo.top - geo.bottom < 30 then
            -- the health bar of a small recipe (raid) has no room for two lines: the name only, as UF.LayoutBars rules for the units
            frame.zuiTwoLine = false
            GF.SyncText(frame)
        end
        local inset = frame.zuiMarkInset or 0
        local width = math.max(geo.barWidth - inset - (geo.identity and 2 or 6), 16)
        local shift = frame.zuiMarkShift or 0
        local main, sub = frame.zuiMain, frame.zuiSub
        local head = frame.zuiHeadRow == true and geo.header or 0
        if geo.identity then
            -- a recipe without a name box (raid cell): the name goes up to the inner edge of the plate and the letters get as small as
            -- NAME_MIN so that at least NAME_CHARS fit; the size of the theme stays where there is room
            local want = D.type.small
            if head == 0 then
                want = math.max(NAME_MIN, math.min(want, floor(width / (NAME_CHARS * GLYPH))))
            end
            if frame.zuiNameSize ~= want then
                frame.zuiNameSize = want
                D.font(main, "strong", want, "theme")
            end
        elseif frame.zuiNameSize then
            frame.zuiNameSize = nil
            D.font(main, "strong", "small", "theme")
        end
        local _, size = main:GetFont()
        if head > 0 then
            -- head row of the family plate: the name on the left, the second text on the right, above the health bar
            local room = math.max(geo.barWidth - 8 - inset, 16)
            width = math.floor(room * (SUB[frame.zuiTextMode] and 0.62 or 1))
        end
        size = type(size) == "number" and size > 0 and size or 11
        local fits = floor(width / (size * GLYPH))
        frame.zuiNameChars = math.max(3, fits)
        if geo.identity and head == 0 and fits < 3 then
            -- three letters would not fit even at the smallest size: cut hard at three and give the string the room they need, so
            -- the client does not shorten it to "..." (the letters reach over the edge of the bar a little)
            width = math.ceil(3 * size * WIDE)
        end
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
