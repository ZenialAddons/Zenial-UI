local ADDON, ns = ...

local C, D, E, L = ns.C, ns.D, ns.E, ns.L
local GF = ns.GroupFrames

local pcall, type = pcall, type

-- The cast bar under a party member (settings: party.memberCast). Each button of the party header gets a plain child
-- bar of the shared cast display (ns.Cast, Modules/Castbars/Cast.lua): the bar follows the unit of the button through
-- the UNIT_SPELLCAST_* events of that unit and shows the cast with the same secret-safe paths as the castbars and the
-- nameplates (progress by StatusBar:SetTimerDuration with the duration object, name and icon straight into the
-- widgets, "cannot be interrupted" through the boolean-driven setters). Nothing in here reads or compares a cast
-- value, and nothing runs per frame: the client moves the bar.
-- The bar is not a secure frame (no mouse, no unit attributes), so it may show, hide and change in combat and puts no
-- restriction on its parent. Creating and placing it (child of a protected button) waits for the end of combat
-- (MC.Sync). With the setting off, in a raid or without a group nothing is bound: no events are registered.
local MC = {}
GF.MemberCast = MC

local SYNC = "zui_gf_membercast_sync"
local OWNER = "groupframes"
local ICON_MIN, NAME_MIN = 8, 12 -- bar height from which the icon / the spell name show

local frames = {} -- the real bars, in creation order
local previews = {} -- the example bars on the preview frames
local running = false

-- One settings table for every bar (Cast.Create keeps it; the bars share it). The bar is the plain look of the cast
-- bars: the colours of the target castbar, so a changed theme or colour shows here too.
local CFG = { height = 8, icon = "none", showName = false, showTime = false, showShield = false,
    flashOnInterrupt = false, art = "plain" }

local function colorOf(source, key, fallback)
    local v = source and source[key]
    if type(v) == "table" and type(v[1]) == "number" and type(v[2]) == "number" and type(v[3]) == "number" then
        return { v[1], v[2], v[3] }
    end
    local r, g, b = D.color(fallback)
    return { r, g, b }
end

local function configure(height)
    local source = ns.Castbars and ns.Castbars.db and ns.Castbars.db.target
    CFG.height = height
    CFG.icon = height >= ICON_MIN and "left" or "none"
    CFG.showName = height >= NAME_MIN
    CFG.colorCast = colorOf(source, "colorCast", "accent")
    CFG.colorChannel = colorOf(source, "colorChannel", "info")
    CFG.colorShielded = colorOf(source, "colorShielded", "muted")
end

-- Size and look of one bar (settings change, theme change, creation).
local function style(bar, height)
    ns.Cast.SetSize(bar, nil, height)
    ns.Cast.Style(bar, CFG)
end

-- Anchors the bar below the member (above it when the members grow upwards: the gap between two members lies there).
local function arrange(bar, member, spec)
    local gap = spec.castGap
    bar:ClearAllPoints()
    if spec.mdy > 0 then
        bar:SetPoint("BOTTOMLEFT", member, "TOPLEFT", 0, gap)
        bar:SetPoint("BOTTOMRIGHT", member, "TOPRIGHT", 0, gap)
    else
        bar:SetPoint("TOPLEFT", member, "BOTTOMLEFT", 0, -gap)
        bar:SetPoint("TOPRIGHT", member, "BOTTOMRIGHT", 0, -gap)
    end
end

-- Binding -------------------------------------------------------------------------------------------------------------------

-- Hands the bar its unit (or none): Cast.SetUnit registers the unit events and reads the cast that runs now.
local function bind(bar)
    local unit = running and bar.zuiOn and bar.zuiUnit or nil
    if unit then
        if bar.unit ~= unit then
            ns.Cast.SetUnit(bar, unit)
        end
    elseif bar.unit then
        ns.Cast.SetUnit(bar, nil)
    end
end

-- The unit of the member button changed (the secure header reassigns buttons also in combat): the bar follows it.
-- `unit` is nil when the button has none.
function MC.SetUnit(bar, unit)
    if type(unit) ~= "string" then
        unit = nil
    end
    if bar.zuiUnit == unit then
        return
    end
    bar.zuiUnit = unit
    if running and bar.zuiOn then
        local ok, err = pcall(bind, bar)
        if not ok then
            C.LogFailure("groupframes.membercast", err)
        end
    end
end

function MC.Enabled()
    local gs = GF.settings("party")
    local mc = gs and gs.memberCast
    return type(mc) == "table" and mc.enabled == true
end

-- Only in a party (not a raid) that the group frames show, with the switch on.
local function wanted()
    local gs = GF.settings("party")
    if not gs or gs.enabled ~= true or gs.useRaidStyle == true or not MC.Enabled() then
        return false
    end
    return IsInGroup() == true and not IsInRaid()
end

-- Binds or releases every bar to match the situation; nothing protected, so it also runs in combat. `reread`: the
-- group changed, so the cast of every unit is read once more (a member may stand behind the same unit now).
function MC.Update(reread)
    running = wanted()
    for i = 1, #frames do
        local bar = frames[i]
        local ok, err = pcall(bind, bar)
        if not ok then
            C.LogFailure("groupframes.membercast", err)
        elseif reread and bar.unit then
            pcall(ns.Cast.Refresh, bar, true)
        end
    end
end

-- Frames ------------------------------------------------------------------------------------------------------------------

local function create(member)
    local bar = ns.Cast.Create(member, CFG, { owner = OWNER })
    bar.zuiUnit = member:GetAttribute("unit")
    if type(bar.zuiUnit) ~= "string" then
        bar.zuiUnit = nil
    end
    return bar
end

local function ensure(member)
    local bar = member.zuiMC
    if bar then
        return bar
    end
    local ok, result = pcall(create, member)
    if not ok then
        C.LogFailure("groupframes.membercast", result)
        GF.report(result)
        return nil
    end
    member.zuiMC = result
    frames[#frames + 1] = result
    return result
end

-- Brings the bars in line with the settings: creates them for every party button (switch on), places them, or puts
-- them away (switch off). Out of combat, otherwise after combat.
function MC.Sync()
    if C.inCombat() then
        E.AfterCombat(SYNC, MC.Sync)
        return
    end
    local on = MC.Enabled()
    if not on and #frames == 0 then
        MC.Update()
        return
    end
    if on then
        local gs = GF.settings("party")
        local spec = GF.Spec("party", gs, GF.bracket or "small", GF.specs.party)
        local list = GF.children.party
        configure(spec.castH)
        for i = 1, #list do
            local member = list[i]
            local bar = ensure(member)
            if bar then
                bar.zuiOn = true
                style(bar, spec.castH)
                arrange(bar, member, spec)
            end
        end
    else
        for i = 1, #frames do
            frames[i].zuiOn = false
        end
    end
    MC.Update()
end

-- A party button appeared (the header creates buttons itself): the new one gets its bar in the next frame.
function MC.ChildAdded()
    if MC.Enabled() then
        E.NextFrame(SYNC, MC.Sync)
    end
end

-- The theme changed: the bars take the colours and fonts again (a look only, also fine in combat).
function MC.Restyle()
    local gs = GF.settings("party")
    if not gs then
        return
    end
    local spec = GF.Spec("party", gs, GF.bracket or "small", GF.specs.party)
    if not spec.castH then
        return
    end
    configure(spec.castH)
    for i = 1, #frames do
        if frames[i].zuiOn then
            style(frames[i], spec.castH)
        end
    end
    for i = 1, #previews do
        if previews[i]:IsShown() then
            style(previews[i], spec.castH)
        end
    end
end

function MC.Running()
    return running
end

-- Preview ------------------------------------------------------------------------------------------------------------------

-- A plain example bar under (or over) a preview frame, half full. `spec` is the arrangement of the party (castH is
-- nil while the switch is off, which puts the bar away).
function MC.ShowPreview(member, spec)
    local bar = member.zuiPrevMC
    if not spec.castH then
        MC.HidePreview(member)
        return
    end
    configure(spec.castH)
    if not bar then
        bar = ns.Cast.Create(member, CFG, { owner = OWNER })
        member.zuiPrevMC = bar
        previews[#previews + 1] = bar
    end
    style(bar, spec.castH)
    arrange(bar, member, spec)
    ns.Cast.SetPreview(bar, { name = L("Feuerball", "Fireball"), icon = "Interface\\Icons\\Spell_Fire_FlameBolt",
        duration = 3, progress = 0.5, interruptible = true })
end

function MC.HidePreview(member)
    local bar = member.zuiPrevMC
    if bar then
        ns.Cast.SetPreview(bar, nil)
        bar:Hide()
    end
end
