local ADDON, ns = ...

local C, AB, L = ns.C, ns.AB, ns.L

-- Silences Blizzard's main and multi action bars once the replacement stands, through ns.Blizz.Silence (drop the
-- bar's own events, re-parent it to a hidden frame, hide it through HideBase). Protected frames are involved, so out
-- of combat only.
--
-- The pet and stance bars have their own file (Special.lua: AB.HideBlizzardSpecial).
-- Left alone on purpose: totem, possess, extra action, override and vehicle bars, the micro menu, the
-- bags bar, the status tracking bars and everything of Edit Mode. No Blizzard function is called and no field is
-- written on a Blizzard frame. The buttons inside the hidden bars are not touched either: Blizzard's shared event
-- frames keep updating them while the bars are hidden (their range registration ends with OnHide).

AB.blizzardHidden = false

-- Does what the bars were promised to be: the expected buttons exist with their slot attributes, and the main bar
-- has its paging driver. Returns true, or false and the reason.
function AB.SelfCheck()
    local enabled = 0
    for n = 1, AB.NUM_BARS do
        local cfg = AB.Cfg(n)
        if cfg and cfg.enabled then
            enabled = enabled + 1
            local bar = AB.bars[n]
            if not bar or not bar.header then
                return false, string.format(L("Leiste %d wurde nicht erzeugt.", "Bar %d was not created."), n)
            end
            local _, _, _, _, _, _, count = AB.Geometry(cfg)
            if #bar.buttons < count then
                return false, string.format(L("Leiste %d hat nur %d von %d Tasten.", "Bar %d has %d of %d buttons."),
                    n, #bar.buttons, count)
            end
            for i = 1, count do
                local b = bar.buttons[i]
                if b:GetName() ~= "ZenialUIBar" .. n .. "Button" .. i or b:GetID() ~= i
                    or b:GetAttribute("type") ~= "action" or type(b:GetAttribute("actionpage")) ~= "number" then
                    return false, string.format(L("Taste %d der Leiste %d hat keine Slot-Attribute.",
                        "Button %d of bar %d has no slot attributes."), i, n)
                end
            end
            if n == 1 and not (bar.header.zuiPageDriver and bar.header:GetAttribute("_onstate-page")) then
                return false, L("Der Seitenwechsel der Leiste 1 ist nicht registriert.",
                    "The paging driver of bar 1 is not registered.")
            end
        end
    end
    local ok, why = AB.SpecialSelfCheck()
    if not ok then
        return false, why
    end
    return true, nil, enabled
end

local function silence(name)
    local frame = _G[name]
    if type(frame) ~= "table" or type(frame.SetParent) ~= "function" then
        return false
    end
    -- the bars are Edit Mode action bars: they carry HideBase, which ns.Blizz.Silence uses instead of Hide
    return ns.Blizz.Silence(frame, "actionbars.blizzard", { name = name })
end

-- Returns the number of bars that were silenced. Never in combat: callers use AB.Defer.
function AB.HideBlizzard()
    if C.inCombat() or AB.blizzardHidden then
        return 0
    end
    local count = 0
    for n = 1, AB.NUM_BARS do
        if silence(AB.BARS[n].blizzard) then
            count = count + 1
        end
    end
    AB.blizzardHidden = true
    return count
end
