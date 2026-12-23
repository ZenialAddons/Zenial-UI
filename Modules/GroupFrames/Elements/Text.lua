local ADDON, ns = ...

local C, D, UF = ns.C, ns.D, ns.UF
local GF = ns.GroupFrames
local Text = UF.Text

local floor = math.floor

-- The text of a group frame. Modes (`text`): name; name-deficit (the name, and the missing health below it when it
-- is not full); deficit; percent; health-percent (health and percentage in one line); name-health-percent; none. The missing health and the percentage come from the library's formatter
-- (UnitHealthMissing / UnitHealth / UnitHealthPercent through AbbreviateNumbers and SetFormattedText, a zero hidden by alpha), so
-- secret health never meets Lua arithmetic. A readable name is measured against the room of its place (frame.zuiNameRoom, set by the
-- layout) on a new name or a layout, never on a health update, and shortened to the whole characters that fit (UF.FitText), so a narrow
-- raid cell shows "Thess" and not the client's "Th..."; a secret name is cut by the width of its text (fixed width, word wrap off).
-- The room counts the leader marker only on the frame that shows it (GF.TextInset). A value never shows a "...": the layout fits the
-- widest text of its kind once (VALUE_WIDE), drops the second value of "value  percent" when both do not fit, and hides a second line
-- that does not fit at all. Dead, ghost and offline units show their word (Elements/Status.lua) and a dimmed name.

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

-- The characters a name keeps at least (similar names stay apart), the fewest letters the client gets to draw before a "...", and the
-- smallest name size of a recipe without a name box. NAME_SAMPLE: four letters of a name, measured to choose that size.
local NAME_CHARS, NAME_FLOOR, NAME_MIN = UF.NAME_MIN_CHARS or 4, 3, 8
local NAME_SAMPLE = "Morw"

-- The name in the room of its place. A name that keeps fewer than NAME_FLOOR characters there gets those three and the width they
-- need (the letters reach over the edge a little), never the client's "..." alone. Measures only a new name, room or font
-- (UF.FitCached); a secret name goes to the font string as it is.
local function setName(frame, fs, name)
    local room = frame.zuiNameRoom
    if not room then
        fs:SetText(name)
        return
    end
    local out, kept, whole = UF.FitCached(frame, "zuiNameFit", fs, name, room)
    local width = room
    if not whole and (kept or 0) < NAME_FLOOR then
        out = UF.FirstChars(name, NAME_FLOOR)
        width = math.ceil((UF.TextWidth(fs, out) or room) + 1)
    end
    frame.zuiNameChars = kept
    if frame.zuiMainW ~= width then
        frame.zuiMainW = width
        fs:SetWidth(width)
    end
    fs:SetText(out)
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
            setName(frame, fs, fake.name or "")
        else
            local plain = C.FullName(frame.unit)
            if plain then
                setName(frame, fs, plain)
            else
                C.SetUnitName(fs, frame.unit)
            end
        end
        return
    end
    -- the value: the kind that fits its room (fitValue, the layout)
    kind = frame.zuiMainValue or kind
    if fake then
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
    local kind = frame.zuiSubValue or SUB[frame.zuiTextMode] or "deficit"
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
    local showSub = SUB[frame.zuiTextMode] ~= nil and room and not state and not icon and not frame.zuiSubOff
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

-- The largest size up to `cap` at which the widest value text is not wider than `w` (in the number font, or the font of `role`).
local function fitSize(w, cap, texts, role)
    if not probe then
        probe = UIParent:CreateFontString(nil, "OVERLAY")
        probe:SetWordWrap(false)
    end
    local size = floor(cap)
    while size > MIN_SIZE do
        D.font(probe, role or "number", size, "theme")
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

-- The widest text of each value kind (group members stay below 100k health), and the kind a value of two parts keeps when both do not
-- fit: the percentage. Decided once per layout by these texts, never by the value shown, so 99 % and 100 % never switch it.
local VALUE_WIDE = { deficit = { WIDEST }, percent = { "100%" }, ["current-percent"] = { "99.9K  100%" } }
local VALUE_NARROW = { ["current-percent"] = "percent" }

local function fitsIn(fs, texts, w)
    for i = 1, #texts do
        local tw = UF.TextWidth(fs, texts[i])
        if tw and tw > w then
            return false
        end
    end
    return true
end

-- The value kind that fits `w` in the font `fs` has now: the kind itself, else its narrower kind; nil when neither fits.
local function fitKind(fs, kind, w)
    while kind do
        local texts = VALUE_WIDE[kind]
        if not texts or fitsIn(fs, texts, w) then
            return kind
        end
        kind = VALUE_NARROW[kind]
    end
    return nil
end

-- The main text as a value (a mode without the name) in `w`: the kind that fits at the size of the layout, else the narrowest kind at
-- the size where it fits (down to MIN_SIZE, in the role of the font). Sets frame.zuiMainValue (nil: the kind of the mode).
local function fitMainValue(frame, fs, w, role, outline)
    local m = frame.zuiTextMode
    local kind = VALUE_KIND[m] or m
    frame.zuiMainValue = nil
    if not VALUE_WIDE[kind] then
        return
    end
    local fit = fitKind(fs, kind, w)
    if not fit then
        fit = VALUE_NARROW[kind] or kind
        D.font(fs, role, fitSize(w, D.type.small, VALUE_WIDE[fit], role), outline)
        frame.zuiNameSize = -1 -- the next layout sets the size of the name again
    end
    if fit ~= kind then
        frame.zuiMainValue = fit
    end
end

-- The second line (the value below or beside the name) in `w`: the kind that fits at its size, else none (frame.zuiSubOff: it goes
-- whole, a number never shows a "...").
local function fitSubValue(frame, fs, w)
    local kind = SUB[frame.zuiTextMode]
    frame.zuiSubValue, frame.zuiSubOff = nil, nil
    if not kind then
        return
    end
    local fit = fitKind(fs, kind, w)
    if not fit then
        frame.zuiSubOff = true
    elseif fit ~= kind then
        frame.zuiSubValue = fit
    end
end

-- The largest name size up to `cap` (and at least NAME_MIN) at which four letters of a name fit `w`, measured once per layout.
local nameProbe
local function nameSize(w, cap)
    if not nameProbe then
        nameProbe = UIParent:CreateFontString(nil, "OVERLAY")
        nameProbe:SetWordWrap(false)
        nameProbe:Hide()
    end
    local size = floor(cap)
    while size > NAME_MIN do
        D.font(nameProbe, "strong", size, "theme")
        nameProbe:SetText(NAME_SAMPLE)
        if nameProbe:GetStringWidth() <= w then
            break
        end
        size = size - 1
    end
    return math.max(size, NAME_MIN)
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
        local kind = VALUE_KIND[m] or m
        D.font(main, "number", fitSize(vb.w, math.min(vb.h, D.type.small), VALUE_WIDE[kind]), "theme")
        main:SetTextColor(SWAP_READOUT[1], SWAP_READOUT[2], SWAP_READOUT[3])
    else
        -- the size of the name fits the zone (or the box) once, here: at most the height minus 2 px, the size of the theme as the limit
        local room = (not valueBox and ink and box.zone.h) or mb.h
        D.font(main, valueBox and "number" or "strong", math.max(MIN_SIZE, math.min(D.type.small, room - 2)), outline)
    end
    main:SetWordWrap(false)
    -- the name stops before the value when both stand in one row
    local left, right = mb.l, mb.l + mb.w
    if not valueBox and frame.zuiIdSub and vb.t < mb.t + mb.h and vb.t + vb.h > mb.t and vb.l > mb.l and vb.l < right then
        right = vb.l
    end
    local width = math.max(right - left, 1)
    frame.zuiNameRoom = width
    main:ClearAllPoints()
    main:SetPoint("TOPLEFT", frame, "TOPLEFT", left, -mb.t)
    main:SetSize(width, mb.h)
    frame.zuiMainW = width
    if valueBox then
        fitMainValue(frame, main, width, "number", "theme")
    else
        frame.zuiMainValue = nil
    end
    local justify = valueBox and (art.value.justify or "RIGHT") or (spec and spec.justify or "LEFT")
    main:SetJustifyH(justify)
    main:SetJustifyV("MIDDLE")
    sub:ClearAllPoints()
    frame.zuiSubSizeNow = nil
    frame.zuiSubValue, frame.zuiSubOff = nil, nil
    if frame.zuiIdSub or frame.zuiIdReadout then
        sub:SetPoint("TOPLEFT", frame, "TOPLEFT", vb.l, -vb.t)
        sub:SetSize(vb.w, vb.h)
        sub:SetJustifyH(art.value.justify or "RIGHT")
        sub:SetJustifyV("MIDDLE")
        if readout then
            local cap = math.min(vb.h, D.type.small)
            frame.zuiSubValueSize = fitSize(vb.w, cap, VALUE_WIDE[SUB[m]])
            frame.zuiSubWordSize = math.min(frame.zuiSubValueSize, fitSize(vb.w, cap, WORD_TEXTS))
            subSize(frame, false)
            sub:SetTextColor(SWAP_READOUT[1], SWAP_READOUT[2], SWAP_READOUT[3])
        else
            D.font(sub, "number", "tiny", "theme")
            sub:SetTextColor(D.color("muted"))
        end
        fitSubValue(frame, sub, vb.w)
    end
    GF.SyncText(frame)
    return true
end

local element

-- The leader marker came or went on this frame (Marks.lua): the text of a cell without a name box takes the room it leaves (or gives it
-- back). Font strings only, no protected frame: safe in combat.
function GF.RefitText(frame)
    if element and frame.zuiMain and frame.zuiGeo and not frame.zuiIdBoxed then
        element.Layout(frame)
    end
end

element = UF.Element("grouptext", {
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
        -- the room the symbols take at the sides; the leader marker only on the frame that shows it (Marks.lua)
        local inset, shift = GF.TextInset(frame)
        local width = math.max(geo.barWidth - inset - (geo.identity and 2 or 6), 16)
        local main, sub = frame.zuiMain, frame.zuiSub
        local head = frame.zuiHeadRow == true and geo.header or 0
        if geo.identity then
            -- a recipe without a name box (raid cell): the name goes up to the inner edge of the plate; the letters get smaller (down to
            -- NAME_MIN) only where four letters of a name do not fit at the size of the theme
            local want = D.type.small
            if head == 0 then
                want = nameSize(width, want)
            end
            if frame.zuiNameSize ~= want then
                frame.zuiNameSize = want
                D.font(main, "strong", want, "theme")
            end
        elseif frame.zuiNameSize then
            frame.zuiNameSize = nil
            D.font(main, "strong", "small", "theme")
        end
        if head > 0 then
            -- head row of the family plate: the name on the left, the second text on the right, above the health bar
            local room = math.max(geo.barWidth - 8 - inset, 16)
            width = math.floor(room * (SUB[frame.zuiTextMode] and 0.62 or 1))
        end
        -- a readable name is cut to this room (setName), a value fits it whole (fitMainValue)
        frame.zuiNameRoom, frame.zuiMainW = width, nil
        main:ClearAllPoints()
        sub:ClearAllPoints()
        if head > 0 then
            local left = geo.barLeft + 4 + inset
            main:SetPoint("TOPLEFT", frame, "TOPLEFT", left, -geo.inset)
            main:SetSize(width, head)
            main:SetJustifyH("LEFT")
            main:SetJustifyV("MIDDLE")
            sub:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -(geo.barRight + 4), -geo.inset)
            local subW = math.max(frame.zuiW - geo.barLeft - geo.barRight - 8 - inset - width, 12)
            sub:SetSize(subW, head)
            sub:SetJustifyH("RIGHT")
            sub:SetJustifyV("MIDDLE")
            frame.zuiMainW = width
            fitMainValue(frame, main, width, "strong", "theme")
            fitSubValue(frame, sub, subW)
        else
            main:SetJustifyH("CENTER")
            sub:SetJustifyH("CENTER")
            main:SetHeight(0)
            sub:SetHeight(0)
        end
        if head == 0 then
            if frame.zuiTwoLine then
                main:SetPoint("TOP", hb, "TOP", shift, -2)
            else
                main:SetPoint("CENTER", hb, "CENTER", shift, 0)
            end
            main:SetWidth(width)
            frame.zuiMainW = width
            sub:SetPoint("BOTTOM", hb, "BOTTOM", shift, 2)
            sub:SetWidth(width)
            fitMainValue(frame, main, width, "strong", "theme")
            fitSubValue(frame, sub, width)
        end
        if frame.zuiHeadSeen ~= (head > 0) then
            frame.zuiHeadSeen = head > 0
        end
        -- the texts in their new room (a name cut to it): measured here, with the layout
        GF.SyncText(frame)
    end,

    Preview = function(frame)
        GF.SyncText(frame)
    end,
})
