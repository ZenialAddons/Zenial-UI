local ADDON, ns = ...

local C, D, E, UF = ns.C, ns.D, ns.E, ns.UF
local GF = ns.GroupFrames
local Text = UF.Text

local UnitIsConnected, UnitIsDeadOrGhost, UnitIsGhost = UnitIsConnected, UnitIsDeadOrGhost, UnitIsGhost
local secret = C.secret

-- UnitHasIncomingResurrection, GetReadyCheckStatus and C_IncomingSummon are used by Blizzard's own compact frames
-- (CompactUnitFrame.lua) but are not in the generated API documentation, so their secrecy is unknown: every read
-- goes through a guard and a secret result shows no icon.

-- Dead, ghost and offline (plain booleans) and the centre icon: incoming resurrection, pending summon and the ready
-- check (statuses the client may hide: a secret result shows no icon).
--   offline  muted bar, offline icon, the word
--   dead     dark bar, dead icon, the word
--   ghost    dark bar, dead icon, the word "Geist" / "Ghost"
-- The centre icon is one texture: resurrection > summon > offline > dead > ready check.

local READY_HOLD = 11 -- seconds the result of a ready check stays up (the same time Blizzard's frames keep it)
local KEY_RES, KEY_SUMMON, KEY_READY = "group.resurrect", "group.summon", "group.readycheck"

local WORD = { offline = Text.WORD_OFFLINE, dead = Text.WORD_DEAD, ghost = Text.WORD_GHOST }
local READY_ICON = { ready = "ready", notready = "notready", waiting = "waiting" }
local READY_COLOR = { ready = "success", notready = "danger", waiting = "warning" }
local STATE_COLOR = { offline = "muted", dead = "danger", ghost = "danger" }

local function stateOf(unit)
    if not UnitIsConnected(unit) then
        return "offline"
    end
    if UnitIsDeadOrGhost(unit) then
        return UnitIsGhost(unit) and "ghost" or "dead"
    end
end

-- Reading the three statuses ------------------------------------------------------------------------------------------

local function readRes(frame)
    local value = frame.zuiGS.resurrect and UnitHasIncomingResurrection(frame.unit)
    -- a secret boolean cannot be tested: no icon
    frame.zuiRes = value ~= nil and not secret(value) and value == true
    return true
end

local function readSummon(frame)
    local on = false
    if frame.zuiGS.summon then
        local has = C_IncomingSummon.HasIncomingSummon(frame.unit)
        if not secret(has) and has == true then
            local status = C_IncomingSummon.IncomingSummonStatus(frame.unit)
            on = not secret(status) and status == Enum.SummonStatus.Pending
        end
    end
    frame.zuiSummon = on
    return true
end

local function readReady(frame)
    if not frame.zuiGS.readyCheck then
        frame.zuiReady = nil
        return true
    end
    local status = GetReadyCheckStatus(frame.unit)
    local value
    if not secret(status) and READY_ICON[status] then
        value = status
    elseif GF.readyHold then
        -- the check is over; the client may already answer nil, the result stays up for READY_HOLD seconds
        value = frame.zuiReady
    end
    if GF.readyHold and value == "waiting" then
        value = "notready" -- whoever did not answer is not ready
    end
    frame.zuiReady = value
    return true
end

-- A failing status API (guard) shows no icon of that kind; the others carry on.
local function guarded(key, fn, frame, field, empty)
    if C.guard(key, fn, frame) ~= true then
        frame[field] = empty
    end
end

-- The centre icon ----------------------------------------------------------------------------------------------------

local function pickIcon(frame)
    if frame.zuiRes then
        return "resurrect", "success"
    elseif frame.zuiSummon then
        return "summon", "info"
    end
    local state = frame.zuiState
    if state == "offline" then
        return "offline", "muted"
    elseif state then
        return "dead", "danger"
    elseif frame.zuiReady then
        return READY_ICON[frame.zuiReady], READY_COLOR[frame.zuiReady]
    end
end

-- The word of a state stands in the health bar, unless the readout box of the recipe (tactical) shows it (Elements/Text.lua).
local function wordOn(frame)
    return frame.zuiState ~= nil and not frame.zuiIdReadout
end

-- The shift of the centre of the text (the symbols at the sides, Marks.lua).
local function textShift(frame)
    if GF.TextInset then
        local _, shift = GF.TextInset(frame)
        return shift
    end
    return frame.zuiMarkShift or 0
end

-- Modes: "word" beside the word of a state; "name" beside the name of a one-line frame (the text element gives the name the room
-- after the icon and places it, Elements/Text.lua GF.PlaceNameIcon: the icon stands beside the name, not in its place); "bottom" in
-- the second line; "center" in the middle of the bar (a frame whose line shows a value).
local function placeCentre(frame, withWord)
    local tex = frame.zuiCentre
    local mode = withWord and "word" or (frame.zuiNameIcon and "name") or (frame.zuiTwoLine and "bottom" or "center")
    if frame.zuiCentreMode == mode then
        return
    end
    frame.zuiCentreMode = mode
    tex:ClearAllPoints()
    if mode == "name" then
        if GF.PlaceNameIcon then
            GF.PlaceNameIcon(frame)
        end
    elseif mode == "word" then
        tex:SetPoint("RIGHT", frame.zuiWord, "LEFT", -2, 0)
    elseif mode == "bottom" then
        tex:SetPoint("BOTTOM", frame.zuiHealth, "BOTTOM", textShift(frame), 2)
    else
        tex:SetPoint("CENTER", frame.zuiHealth, "CENTER", textShift(frame), 0)
    end
end

-- The text element moved the name or the icon left or took the place beside the name (Elements/Text.lua): the icon goes where it now
-- belongs.
function GF.PlaceCentre(frame)
    frame.zuiCentreMode = nil
    if frame.zuiCentreName then
        placeCentre(frame, wordOn(frame))
    end
end

local function showCentre(frame)
    local icon, color = pickIcon(frame)
    local tex = frame.zuiCentre
    -- a word that has no room for the icon beside it stands alone (fitWord): it says the state itself
    if icon ~= nil and frame.zuiWordIcon == false and wordOn(frame) then
        icon = nil
    end
    if icon == nil then
        if frame.zuiCentreName ~= nil then
            frame.zuiCentreName = nil
            tex:Hide()
        end
    else
        placeCentre(frame, wordOn(frame))
        if frame.zuiCentreName ~= icon then
            frame.zuiCentreName = icon
            D.setIcon(tex, icon)
            tex:SetVertexColor(D.color(color))
            tex:Show()
        end
    end
    -- a one-line frame shows the icon beside the name (Elements/Text.lua), a value gives its line to the icon
    frame.zuiCentreOn = icon ~= nil and frame.zuiState == nil
    if GF.SyncText then
        GF.SyncText(frame)
    end
end

-- The word moves between the bar and the readout box when the layout of the text changes it (called by GF.SyncText).
function GF.SyncWord(frame)
    if frame.zuiState then
        local on = wordOn(frame)
        if frame.zuiWord:IsShown() ~= on then
            frame.zuiWord:SetShown(on)
            frame.zuiCentreMode = nil
            if frame.zuiCentreName then
                placeCentre(frame, on)
            end
        end
    end
end

-- The word of a state stays inside its cell: centred in the room of the text when it fits there with the centre icon beside it, else
-- centred on the whole bar, else without the icon (frame.zuiWordIcon = false: the word says the state), else at the size where it fits.
-- The three words are fixed: measured with the layout, never on an update. Returns the shift of the word.
local WORD_LIST = { Text.WORD_OFFLINE, Text.WORD_DEAD, Text.WORD_GHOST }
local WORD_MIN = 6
-- The widest of the three words per font (file -> flags -> size): every frame of a raid has the same font, so the words are
-- measured once per font and not on every layout of every frame. A width that could not be measured (nil or 0, a font the client has
-- not loaded yet) is not kept. Emptied when the theme or the scale changes (the fonts change with them).
local widestOf = {}
local function forgetWidths()
    widestOf = {}
end
E.On("ZUI_THEME_CHANGED", forgetWidths, "groupframes.words")
E.On("ZUI_SCALE_CHANGED", forgetWidths, "groupframes.words")

local function widestWord(word)
    local file, size, flags = word:GetFont()
    flags = flags or ""
    local byFlags = file and widestOf[file]
    local bySize = byFlags and byFlags[flags]
    local known = bySize and size and bySize[size]
    if known then
        return known
    end
    local widest, whole = 0, true
    for i = 1, #WORD_LIST do
        local w = UF.TextWidth(word, WORD_LIST[i])
        if w and w > 0 then
            widest = math.max(widest, w)
        else
            whole = false
        end
    end
    if whole and file and type(size) == "number" then
        if not byFlags then
            byFlags = {}
            widestOf[file] = byFlags
        end
        if not bySize then
            bySize = {}
            byFlags[flags] = bySize
        end
        bySize[size] = widest
    end
    return widest
end

local function fitWord(frame)
    local word, geo = frame.zuiWord, frame.zuiGeo
    D.font(word, "strong", "small", "theme")
    frame.zuiWordIcon = true
    if not geo or not UF.TextWidth then
        return textShift(frame)
    end
    -- the same margin as the name (Elements/Text.lua): 1 px of the bar on each side
    local full = math.max((geo.barWidth or frame.zuiW or 0) - 2, 8)
    local inset, shift = 0, 0
    if GF.TextInset then
        inset, shift = GF.TextInset(frame)
    end
    local widest = widestWord(word)
    local icon = (frame.zuiCentre:GetWidth() or 0) + 2
    if widest + icon <= full - inset then
        return shift
    end
    if widest + icon <= full then
        return 0
    end
    frame.zuiWordIcon = false
    if widest > full then
        local size = math.floor(D.type.small or 11)
        while size > WORD_MIN and widest > full do
            size = size - 1
            D.font(word, "strong", size, "theme")
            widest = widestWord(word)
        end
    end
    return 0
end

-- The leader marker came or went (Marks.lua): the word and the centre icon follow the room of the text.
function GF.RefitWord(frame)
    if frame.zuiWord and frame.zuiGeo then
        UF.elements.groupstatus.Layout(frame)
        if frame.zuiState or frame.zuiCentreName then
            showCentre(frame)
        end
    end
end

-- The state ----------------------------------------------------------------------------------------------------------

local function paintBar(frame, state, previous, fake)
    local bar = frame.zuiHealth
    if state == "dead" or state == "ghost" then
        frame.zuiHr = nil
        D.barColor(bar, D.color("raised"))
    elseif previous == "dead" or previous == "ghost" then
        frame.zuiHr = nil
        if fake then
            UF.elements.health.Preview(frame, fake)
        else
            UF.elements.health.Update(frame)
        end
    end
end

local function applyState(frame, state, fake)
    local previous = frame.zuiState
    frame.zuiState = state
    paintBar(frame, state, previous, fake)
    local word = frame.zuiWord
    if state then
        word:SetText(WORD[state])
        word:SetTextColor(D.color(STATE_COLOR[state]))
        word:SetShown(not frame.zuiIdReadout)
    else
        word:Hide()
    end
    frame.zuiCentreMode = nil
    showCentre(frame)
end

-- The library's health element repaints the class colour on a full update and on a connection change; a dead or ghost
-- unit gets its dark bar back right after.
local function repaint(frame)
    local state = frame.zuiState
    if state == "dead" or state == "ghost" then
        paintBar(frame, state, nil)
    end
end

-- Health, connection and flag events only decide the state.
local function life(frame, event)
    local state = stateOf(frame.unit)
    if state ~= frame.zuiState then
        applyState(frame, state)
    elseif event == "UNIT_CONNECTION" then
        repaint(frame)
    end
end

local function full(frame)
    guarded(KEY_RES, readRes, frame, "zuiRes", false)
    guarded(KEY_SUMMON, readSummon, frame, "zuiSummon", false)
    guarded(KEY_READY, readReady, frame, "zuiReady", nil)
    local state = stateOf(frame.unit)
    if state ~= frame.zuiState then
        applyState(frame, state)
    else
        repaint(frame)
        showCentre(frame)
    end
end

local function onRes(frame)
    guarded(KEY_RES, readRes, frame, "zuiRes", false)
    showCentre(frame)
end

local function onSummon(frame)
    guarded(KEY_SUMMON, readSummon, frame, "zuiSummon", false)
    showCentre(frame)
end

local function onReady(frame, event)
    if event == "READY_CHECK" then
        GF.readyHold = false
    elseif event == "READY_CHECK_FINISHED" then
        GF.readyHold = true
    end
    guarded(KEY_READY, readReady, frame, "zuiReady", nil)
    showCentre(frame)
end

-- The result of a finished ready check disappears after READY_HOLD seconds: one timer for all frames.
local holdGeneration = 0

local function endHold(generation)
    if generation ~= holdGeneration or not GF.readyHold then
        return
    end
    GF.readyHold = false
    GF.EachChild(nil, function(frame)
        if frame.unit ~= nil and frame:IsShown() then
            onReady(frame, nil)
        end
    end)
end

-- Called once when a ready check ends (the module listens to READY_CHECK_FINISHED).
function GF.StartReadyHold()
    GF.readyHold = true
    holdGeneration = holdGeneration + 1
    local generation = holdGeneration
    if C_Timer and C_Timer.After then
        C_Timer.After(READY_HOLD, function()
            endHold(generation)
        end)
    end
end

-- Event sets by the features that are on (resurrection, summon, ready check).
local SETS = {}
local function eventSet(gs)
    local mask = (gs.resurrect and 1 or 0) + (gs.summon and 2 or 0) + (gs.readyCheck and 4 or 0)
    local list = SETS[mask]
    if not list then
        list = { "UNIT_HEALTH", "UNIT_CONNECTION", "UNIT_FLAGS" }
        if mask % 2 == 1 then
            list[#list + 1] = "INCOMING_RESURRECT_CHANGED"
        end
        if mask % 4 >= 2 then
            list[#list + 1] = "INCOMING_SUMMON_CHANGED"
        end
        if mask >= 4 then
            list[#list + 1] = "READY_CHECK_CONFIRM"
        end
        SETS[mask] = list
    end
    return list
end

UF.Element("groupstatus", {
    events = function(frame)
        return eventSet(frame.zuiGS)
    end,
    on = { UNIT_HEALTH = life, UNIT_CONNECTION = life, UNIT_FLAGS = life, INCOMING_RESURRECT_CHANGED = onRes,
        INCOMING_SUMMON_CHANGED = onSummon, READY_CHECK_CONFIRM = onReady },
    globalEvents = { "READY_CHECK", "READY_CHECK_FINISHED" },
    Update = function(frame, event)
        if event == "READY_CHECK" or event == "READY_CHECK_FINISHED" then
            return onReady(frame, event)
        end
        full(frame)
    end,

    Create = function(frame)
        local layer = UF.TextLayer(frame)
        frame.zuiWord = D.text(layer, "strong", "small", "theme")
        frame.zuiWord:SetWordWrap(false)
        frame.zuiWord:Hide()
        local tex = layer:CreateTexture(nil, "OVERLAY")
        tex:Hide()
        frame.zuiCentre = tex
    end,

    Style = function(frame)
        local size = math.min(16, math.max(8, math.floor(frame.zuiH * 0.32)))
        frame.zuiCentre:SetSize(size, size)
        frame.zuiTwoLine = frame.zuiH >= 34
        frame.zuiCentreMode, frame.zuiCentreName = nil, nil
        frame.zuiCentre:Hide()
        local gs = frame.zuiGS
        if not gs.resurrect then
            frame.zuiRes = false
        end
        if not gs.summon then
            frame.zuiSummon = false
        end
        if not gs.readyCheck then
            frame.zuiReady = nil
        end
        if frame.zuiState or frame.zuiRes or frame.zuiSummon or frame.zuiReady then
            showCentre(frame)
        end
    end,

    Layout = function(frame)
        local word, hb = frame.zuiWord, frame.zuiHealth
        local shift = fitWord(frame)
        word:ClearAllPoints()
        if frame.zuiTwoLine then
            word:SetPoint("BOTTOM", hb, "BOTTOM", shift, 2)
        else
            word:SetPoint("CENTER", hb, "CENTER", shift, 0)
        end
        frame.zuiCentreMode = nil
        if frame.zuiCentreName then
            placeCentre(frame, wordOn(frame))
        end
    end,

    Preview = function(frame, fake)
        local state = fake.offline and "offline" or (fake.dead and "dead" or nil)
        frame.zuiRes = frame.zuiGS.resurrect == true and frame.zuiPrevExtra == "resurrect"
        frame.zuiSummon = frame.zuiGS.summon == true and frame.zuiPrevExtra == "summon"
        local ready = frame.zuiGS.readyCheck and READY_ICON[frame.zuiPrevExtra] and frame.zuiPrevExtra or nil
        frame.zuiReady = ready
        applyState(frame, state, fake)
    end,
})
