local ADDON, ns = ...

local C, D, E, L = ns.C, ns.D, ns.E, ns.L
local GF = ns.GroupFrames

local pcall, type = pcall, type
local secret = C.secret

-- The target of a party member (settings: party.memberTarget). Each button of the party header gets a child button
-- with the unit of the member plus "target": `useparent-unit` takes the `unit` attribute of the member button and
-- `unitsuffix` appends "target" (SecureButton_GetUnit / SecureButton_GetModifiedUnit in SecureTemplates.lua), so the
-- unit follows the member also when the secure header hands the button another unit in combat; `*type1 = "target"`
-- makes a left click target it. RegisterUnitWatch resolves the same suffixed unit (SecureStateDriverManager_UpdateUnitWatch
-- uses SecureButton_GetUnit): the frame shows while the member has a target and hides itself, in combat too.
-- Everything protected (creating, anchoring, sizing, the watch) happens out of combat (MT.Sync, after combat when need
-- be). The health and the name of a foreign unit may be secret: they only go to StatusBar:SetMinMaxValues / SetValue
-- and to FontString:SetText (D.setBar, C.SetUnitName); nothing here compares or calculates with them.
-- With the setting off, nothing is created and nothing runs.
local MT = {}
GF.MemberTarget = MT

local TICK = "zui_gf_membertarget"
local SYNC = "zui_gf_membertarget_sync"
local INTERVAL = 0.25
local EVENTS = { "UNIT_TARGET" }

local frames = {} -- the real target frames, in creation order
local suffixed = {} -- "party1" -> "party1target", built once per unit
local running = false

local function targetUnit(unit)
    local name = suffixed[unit]
    if not name then
        name = unit .. "target"
        suffixed[unit] = name
    end
    return name
end

-- Content -----------------------------------------------------------------------------------------------------------------

-- Class colour for a player, the reaction colour for anything else, muted when nothing readable is known.
local function paint(frame, unit)
    local r, g, b
    local _, class = UnitClass(unit)
    local player = UnitIsPlayer(unit)
    if not secret(class) and class and not secret(player) and player then
        r, g, b = D.barClassColor(class)
    else
        local reaction = UnitReaction(unit, "player") -- (the stand of the unit to the player: a neutral creature stays neutral)
        if not secret(reaction) and reaction then
            r, g, b = D.tint(D.color(reaction < 4 and "danger" or (reaction == 4 and "warning" or "success")))
        else
            r, g, b = D.tint(D.color("muted"))
        end
    end
    if frame.zuiMr ~= r or frame.zuiMg ~= g or frame.zuiMb ~= b then
        frame.zuiMr, frame.zuiMg, frame.zuiMb = r, g, b
        D.barColor(frame.zuiBar, r, g, b)
    end
end

local function refresh(frame)
    local unit = frame.zuiTU
    if not unit then
        return
    end
    D.setBar(frame.zuiBar, UnitHealth(unit), UnitHealthMax(unit))
    C.SetUnitName(frame.zuiName, unit)
    paint(frame, unit)
end

-- One frame, never more than one failure logged per call; a failing unit does not stop the others.
local function safeRefresh(frame)
    local ok, err = pcall(refresh, frame)
    if not ok then
        C.LogFailure("groupframes.membertarget", err)
    end
end

local function onShow(frame)
    safeRefresh(frame)
end

local function onEvent(frame)
    if frame:IsShown() then
        safeRefresh(frame)
    end
end

-- The shared clock: only frames of members that have a target (shown by the unit watch).
local function tick()
    for i = 1, #frames do
        local frame = frames[i]
        if frame.zuiTU and frame:IsShown() then
            safeRefresh(frame)
        end
    end
end

-- Frame -------------------------------------------------------------------------------------------------------------------

-- Panel, health bar and name of a target frame (the secure button and the preview frame alike).
local function build(frame)
    D.panel(frame, { shadow = false })
    local inset = ns.Pixel.px(2)
    local bar = D.bar(frame, { kind = "health" })
    bar:SetPoint("TOPLEFT", frame, "TOPLEFT", inset, -inset)
    bar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -inset, inset)
    frame.zuiBar = bar
    local layer = CreateFrame("Frame", nil, frame)
    layer:SetAllPoints(frame)
    layer:SetFrameLevel(frame:GetFrameLevel() + 20)
    local name = D.text(layer, "strong", "tiny", "theme")
    name:SetWordWrap(false)
    name:SetJustifyH("CENTER")
    name:SetPoint("CENTER", bar, "CENTER", 0, 0)
    frame.zuiName = name
end

-- The text keeps to the width of the bar (a fixed width, no wrap: a longer name is cut).
local function fitName(frame, width)
    local room = width - 2 * ns.Pixel.px(2) - 6
    frame.zuiName:SetWidth(room < 16 and 16 or room)
end

local function create(member)
    local frame = CreateFrame("Button", nil, member, "SecureUnitButtonTemplate")
    frame:SetAttribute("useparent-unit", true)
    frame:SetAttribute("unitsuffix", "target")
    frame:SetAttribute("*type1", "target")
    frame:RegisterForClicks("AnyUp")
    build(frame)
    frame:SetScript("OnShow", onShow)
    return frame
end

-- The unit of the member button changed (the secure header reassigns buttons also in combat): follows it with the
-- unit event and the content. `unit` is nil when the button has none.
function MT.SetUnit(frame, unit)
    if type(unit) ~= "string" then
        unit = nil
    end
    if frame.zuiUnit == unit then
        return
    end
    frame.zuiUnit = unit
    frame.zuiTU = unit and targetUnit(unit) or nil
    if frame.zuiOn then
        if unit then
            E.UnitEvents(frame, "groupframes", unit, EVENTS, onEvent)
        else
            E.ReleaseUnitFrame(frame)
        end
        if frame.zuiTU and frame:IsShown() then
            safeRefresh(frame)
        end
    end
end

-- A member with the silhouette of a design family: its bars are not as high as the button (the flat bar of the minimal recipe is 9
-- px in 44), so the target frame beside it is as high as the plate with a body, else the bars of the recipe, and sits level with
-- them. Returns the top and the height in frame units, nil for a member without a family silhouette.
local function extent(member)
    local box = member.zuiGFIdentity and member.zuiIdBox
    local art = box and member.zuiIdArt
    if not (art and box.health.shown) then
        return nil
    end
    -- the visible body of the plate: the bars (the lower edge of a plate is toothed or round and does not count)
    local top, bottom = box.health.t, box.health.t + box.health.h
    if box.power.shown then
        bottom = box.power.t + box.power.h
    end
    return top, bottom - top
end

-- Places and sizes the frame by the arrangement (GF.Spec). Out of combat.
local function arrange(frame, member, spec)
    local w, h, gap, vertical = spec.targetW, spec.targetH, spec.targetGap, spec.orientation == "vertical"
    if not vertical and spec.castExtra then
        gap = gap + spec.castExtra -- below the cast bar of the member (MemberCast.lua)
    end
    local top, high = nil, nil
    if vertical then
        top, high = extent(member)
        h = high or h
    end
    if frame.zuiAW == w and frame.zuiAH == h and frame.zuiAG == gap and frame.zuiAV == vertical and frame.zuiAT == top then
        return
    end
    frame.zuiAW, frame.zuiAH, frame.zuiAG, frame.zuiAV, frame.zuiAT = w, h, gap, vertical, top
    frame:SetSize(w, h)
    frame:ClearAllPoints()
    if vertical then
        if top then
            frame:SetPoint("TOPLEFT", member, "TOPRIGHT", gap, -top)
        else
            frame:SetPoint("LEFT", member, "RIGHT", gap, 0)
        end
    else
        frame:SetPoint("TOP", member, "BOTTOM", 0, -gap)
    end
    fitName(frame, w)
end

local function enableFrame(frame)
    frame.zuiOn = true
    RegisterUnitWatch(frame)
    if frame.zuiUnit then
        E.UnitEvents(frame, "groupframes", frame.zuiUnit, EVENTS, onEvent)
    end
end

local function disableFrame(frame)
    frame.zuiOn = false
    UnregisterUnitWatch(frame)
    E.ReleaseUnitFrame(frame)
    frame:Hide()
end

local function ensure(member)
    local frame = member.zuiMT
    if frame then
        return frame
    end
    local ok, result = pcall(create, member)
    if not ok then
        C.LogFailure("groupframes.membertarget", result)
        GF.report(result)
        return nil
    end
    member.zuiMT = result
    frames[#frames + 1] = result
    local unit = member:GetAttribute("unit")
    MT.SetUnit(result, unit)
    return result
end

function MT.Enabled()
    local gs = GF.settings("party")
    local mt = gs and gs.memberTarget
    return type(mt) == "table" and mt.enabled == true
end

-- Brings the target frames in line with the settings: creates them for every party button (switch on), arranges them,
-- or puts them away (switch off). Protected: out of combat, otherwise after combat.
function MT.Sync()
    if C.inCombat() then
        E.AfterCombat(SYNC, MT.Sync)
        return
    end
    local on = MT.Enabled()
    if not on and #frames == 0 then
        MT.UpdateTicker()
        return
    end
    if on then
        local gs = GF.settings("party")
        local spec = GF.Spec("party", gs, GF.bracket or "small", GF.specs.party)
        local list = GF.children.party
        for i = 1, #list do
            local member = list[i]
            local frame = ensure(member)
            if frame then
                arrange(frame, member, spec)
                if not frame.zuiOn then
                    enableFrame(frame)
                end
            end
        end
    else
        for i = 1, #frames do
            if frames[i].zuiOn then
                disableFrame(frames[i])
            end
        end
    end
    MT.UpdateTicker()
end

-- The silhouette of a member changed (another design, another size): the target frame follows. Protected, so out of combat (Sync waits).
function MT.Follow(member)
    local frame = member.zuiMT
    if not frame or not frame.zuiOn then
        return
    end
    local top = extent(member)
    if top ~= frame.zuiAT then
        MT.Sync()
    end
end

-- A party button appeared (the header creates buttons itself): the new one gets its frame in the next frame.
function MT.ChildAdded()
    if MT.Enabled() then
        E.NextFrame(SYNC, MT.Sync)
    end
end

-- Clock ----------------------------------------------------------------------------------------------------------------------

-- Runs only while the switch is on and the player is in a party (not a raid) that the group frames show.
local function wanted()
    local gs = GF.settings("party")
    if not gs or gs.enabled ~= true or gs.useRaidStyle == true or not MT.Enabled() then
        return false
    end
    return IsInGroup() == true and not IsInRaid()
end

function MT.UpdateTicker()
    local want = wanted()
    if want == running then
        return
    end
    running = want
    if want then
        E.Every(TICK, INTERVAL, tick)
    else
        E.Cancel(TICK)
    end
end

function MT.Running()
    return running
end

-- Preview ------------------------------------------------------------------------------------------------------------------

-- A plain frame beside or below a preview frame: an example target, half full. `spec` is the arrangement of the party
-- (targetW is nil while the switch is off, which puts the frame away).
function MT.ShowPreview(member, spec)
    local frame = member.zuiPrevMT
    if not spec.targetW then
        if frame then
            frame:Hide()
        end
        return
    end
    if not frame then
        frame = CreateFrame("Frame", nil, member)
        build(frame)
        D.setBar(frame.zuiBar, 0.5, 1)
        frame.zuiName:SetText(L("Ziel", "Target"))
        member.zuiPrevMT = frame
    end
    frame.zuiAW = nil
    arrange(frame, member, spec)
    D.barColor(frame.zuiBar, D.tint(D.color("danger")))
    frame:Show()
end

function MT.HidePreview(member)
    if member.zuiPrevMT then
        member.zuiPrevMT:Hide()
    end
end
