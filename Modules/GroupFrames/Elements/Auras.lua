local ADDON, ns = ...

local C, E, UF = ns.C, ns.E, ns.UF
local GF = ns.GroupFrames

local pcall, type = pcall, type

-- The aura indicators of a group frame, built on the reusable display of the auras module (ns.Auras.Attach). Three
-- indicators, each switched off on its own; the client filters (native filter strings), the display limits the
-- number by the performance profile (kind = "group"):
--   dispel    one larger icon at the centre right with a border by dispel type, harmful auras the player can dispel
--   debuffs   small icons in a corner (settings debuffs.position, the bottom left by default), harmful auras relevant for
--             raids; the row grows from its corner towards the middle
--   ownBuffs  small icons at the top right, the player's own helpful auras (healing effects) relevant for raids
-- The places in a corner are shared with the role icon and the markers (GF.IconSlots in Elements/Marks.lua).
-- Without ns.Auras nothing is created. A frame that gets its unit in combat (a new raid member) gets its indicators
-- after combat: creating the displays is not a job for a lockdown.

local KINDS = { "dispel", "debuffs", "ownBuffs" }
local AURA_GAP = 2
-- The icons lie on the health bar (frame level +3 over its trail, the incoming heal +4) and on the plate of a family (up to +13), below
-- the texts (+20).
local LEVEL = 14
local FILTER = {
    dispel = "HARMFUL|RAID_PLAYER_DISPELLABLE",
    debuffs = "HARMFUL|RAID",
    ownBuffs = "HELPFUL|PLAYER|RAID",
}
local PREVIEW_UNIT = "preview" -- a token no event ever carries: preview displays never read real auras
-- the growth of a row that starts in a corner: along the bar towards the middle, then away from the edge
local CORNER_GROWTH = { topleft = "RIGHT_DOWN", topright = "LEFT_DOWN", bottomleft = "RIGHT_UP", bottomright = "LEFT_UP" }

-- A family with an identity gives the icons that stand at the right of the bar a fixed place inside its outline (frame.zuiAuraZone,
-- Style.lua): the dispellable debuff first at the far end, then the debuff row of a right corner, then the own effects, each as high
-- as the bar minus 2 and growing to the left. nil: this row stays where the settings put it; 0: no room, the row is off.
local function zoneCount(frame, which)
    local z = frame.zuiAuraZone
    if z and z.on and frame.zuiGeo and frame.zuiGeo.identity then
        return z[which]
    end
    return nil
end

-- What the displays of a frame were styled for: 0 without an aura zone, else the key of the zone (Style.lua).
local function zoneKey(frame)
    local z = frame.zuiAuraZone
    return z and z.on and frame.zuiGeo and frame.zuiGeo.identity and z.key or 0
end

-- The dispellable debuff stands in the dispel icon; the debuff row leaves it out, so it is not shown twice. The client takes it out
-- with a negated filter (the nameplates do the same): nothing about an aura is read here, so a secret aura is never hidden by
-- guesswork. Only while the dispel icon is on, else the debuff would show nowhere.
local function dispelShown(frame)
    return zoneCount(frame, "dispel") ~= 0 and frame.zuiGS.dispel.enabled == true
end

local function filterFor(frame, which)
    if which == "debuffs" and dispelShown(frame) then
        return FILTER.debuffs .. "|!RAID_PLAYER_DISPELLABLE"
    end
    return FILTER[which]
end

local function available()
    local Auras = ns.Auras
    return type(Auras) == "table" and type(Auras.Attach) == "function"
end

local function specFor(frame, which)
    local cfg = frame.zuiGS[which]
    local count = zoneCount(frame, which)
    if count then
        local z = frame.zuiAuraZone
        return { filter = filterFor(frame, which), max = count, size = z.s, spacing = AURA_GAP, perRow = count, growth = "LEFT_DOWN",
            showDuration = true, showTime = false, showStacks = which ~= "dispel", dispelBorder = which ~= "ownBuffs",
            tooltips = false, kind = "group" }
    end
    if which == "dispel" then
        return { filter = FILTER.dispel, max = 1, size = GF.AuraSize(frame, "dispel"), spacing = 2, perRow = 1, growth = "LEFT_DOWN",
            showDuration = true, showTime = false, showStacks = false, dispelBorder = true, tooltips = false,
            kind = "group" }
    end
    local border = which == "debuffs"
    local max = cfg.max
    if border then
        -- the row shows only as many icons as fit at its place (see GF.DebuffFit); the stored maximum stays
        local fit = GF.DebuffFit(frame, GF.IconSlots(frame))
        max = fit and math.min(max, fit) or max
        frame.zuiDebuffMax = max
    end
    return { filter = filterFor(frame, which), max = max, size = GF.AuraSize(frame, which), spacing = 2, perRow = max,
        growth = which == "debuffs" and (CORNER_GROWTH[cfg.position] or "RIGHT_UP") or "LEFT_DOWN", showDuration = true, showTime = false,
        showStacks = true, dispelBorder = border, tooltips = false, kind = "group" }
end

local function place(frame, which)
    local d = frame.zuiAura[which]
    if not d then
        return
    end
    local gs, powerH = frame.zuiGS, frame.zuiGeo.powerH or 0
    if zoneCount(frame, which) then
        -- the rows stand side by side from the far end of the bar: the dispellable debuff, the debuffs, the own effects
        local z = frame.zuiAuraZone
        local at = z.right
        if which ~= "dispel" then
            at = at - (z.dispel or 0) * (z.s + AURA_GAP)
        end
        if which == "ownBuffs" then
            at = at - (z.debuffs or 0) * (z.s + AURA_GAP)
        end
        d:SetAnchor(frame, "TOPLEFT", at, -z.t)
    elseif which == "dispel" then
        d:SetAnchor(frame, "TOPRIGHT", -3, -math.max((frame.zuiH - GF.AuraSize(frame, "dispel")) / 2, 2))
    else
        local slot = GF.IconSlots(frame)
        local s = slot[which]
        if which == "debuffs" then
            -- the width of the frame may have changed since the display was styled
            local fit = GF.DebuffFit(frame, slot)
            if fit and math.min(frame.zuiGS.debuffs.max, fit) ~= frame.zuiDebuffMax then
                d:Restyle(specFor(frame, which))
            end
        end
        local info = GF.CORNER[s.corner]
        d:SetAnchor(frame, info[1], info[2] * s.x, info[3] < 0 and -3 or 3 + (powerH > 0 and powerH + 1 or 0))
    end
end

local function enabledFor(frame, which)
    local count = zoneCount(frame, which)
    if count == 0 then
        return false
    end
    return frame.zuiGS[which].enabled == true
end

-- Brings the displays of one frame in line with the settings: park what is off (suspended, kept for the next time it is
-- switched on: a display is a frame that cannot be freed), restyle what exists, create what is missing (out of combat; a
-- button without a unit gets its displays on the idle token, so a member who arrives in combat has them already).
local function sync(frame)
    if not available() then
        return
    end
    frame.zuiAuraZoneKey = zoneKey(frame)
    local displays = frame.zuiAura
    local idle = frame.zuiAuraIdle
    local unit = frame.zuiPreview and PREVIEW_UNIT or frame.unit or PREVIEW_UNIT
    for i = 1, #KINDS do
        local which = KINDS[i]
        local d = displays[which]
        if not enabledFor(frame, which) then
            if d then
                if d.preview then
                    d:SetPreview(nil)
                end
                d:Suspend()
                idle[which] = d
                displays[which] = nil
            end
        elseif not d and idle[which] then
            d = idle[which]
            idle[which] = nil
            displays[which] = d
            d:Resume(unit)
            d:Restyle(specFor(frame, which))
            place(frame, which)
        elseif d then
            d:Restyle(specFor(frame, which))
            place(frame, which)
        elseif unit ~= nil then
            if C.inCombat() then
                E.AfterCombat(frame.zuiAuraKey, function()
                    sync(frame)
                end)
                return
            end
            local spec = specFor(frame, which)
            spec.level = LEVEL
            local ok, display = pcall(ns.Auras.Attach, frame, unit, spec)
            if ok then
                displays[which] = display
                place(frame, which)
            else
                C.LogFailure("groupframes.auras", display)
                GF.report(display)
            end
        end
    end
end

-- Preview data by indicator.
local function previewList(frame, fake, which)
    local list = {}
    local dispelOn = dispelShown(frame)
    local auras = fake.auras or {}
    for i = 1, #auras do
        local a = auras[i]
        if which == "dispel" then
            if a.harmful and a.dispel then
                list[#list + 1] = a
            end
        elseif which == "debuffs" then
            -- what the dispel icon shows is not repeated here (the same rule as the filter of the row)
            if a.harmful and not (dispelOn and a.dispel) then
                list[#list + 1] = a
            end
        elseif a.own and not a.harmful then
            list[#list + 1] = a
        end
    end
    return list
end

UF.Element("groupauras", {
    -- the full update after a roster change: when the button shows another player under the same token, the client may send no
    -- UNIT_AURA for it. The displays read the auras again when the player behind the token changed or cannot be told (a
    -- secret GUID); an unchanged GUID costs nothing. A refresh without need is harmless.
    Update = function(frame)
        local unit = frame.unit
        if frame.zuiPreview or type(unit) ~= "string" then
            return
        end
        local ok, guid = pcall(UnitGUID, unit)
        if ok and type(guid) == "string" and not C.secret(guid) then
            if guid == frame.zuiAuraGuid then
                return
            end
            frame.zuiAuraGuid = guid
        else
            frame.zuiAuraGuid = nil
        end
        for i = 1, #KINDS do
            local d = frame.zuiAura[KINDS[i]]
            if d and d.unit == unit then
                d:Refresh()
            end
        end
    end,

    Create = function(frame)
        frame.zuiAura = {}
        frame.zuiAuraIdle = {} -- displays that are switched off: suspended, reused when switched on again
        frame.zuiAuraKey = "zui_gf_aura_" .. frame.zuiKey
    end,

    Style = function(frame)
        sync(frame)
    end,

    Layout = function(frame)
        -- the places of a family with an identity changed (size, counts, or the identity itself came or went): the displays are
        -- styled again and the rows that have room now are created or resumed
        if frame.zuiAuraZoneKey ~= zoneKey(frame) then
            sync(frame)
        end
        for i = 1, #KINDS do
            place(frame, KINDS[i])
        end
    end,

    -- the unit changed: the displays follow, and a frame that had no unit yet gets its displays now
    Retarget = function(frame, unit)
        if frame.zuiPreview then
            return
        end
        -- a button without a unit parks its displays on the idle token: no events, no work
        local token = unit or PREVIEW_UNIT
        for i = 1, #KINDS do
            local d = frame.zuiAura[KINDS[i]]
            if d then
                C.guard("groupframes.auras.unit", d.SetUnit, d, token)
            end
        end
        if unit ~= nil then
            sync(frame)
        end
    end,

    Preview = function(frame, fake)
        sync(frame)
        for i = 1, #KINDS do
            local d = frame.zuiAura[KINDS[i]]
            if d then
                d:SetPreview(previewList(frame, fake, KINDS[i]))
            end
        end
    end,
})

-- The preview of this frame ends: the displays go back to their idle state.
function GF.EndAuraPreview(frame)
    local displays = frame.zuiAura
    if not displays then
        return
    end
    for i = 1, #KINDS do
        if displays[KINDS[i]] then
            displays[KINDS[i]]:SetPreview(nil)
        end
    end
end
