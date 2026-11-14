local ADDON, ns = ...

local C, E, Auras = ns.C, ns.E, ns.Auras

-- Silences Blizzard's buff and debuff frames (Blizzard_BuffFrame/BuffFrame.xml: "BuffFrame", "DebuffFrame")
-- once the ZenialUI replacement exists, with the technique of Modules/UnitFrames/Blizzard.lua: drop all events,
-- hide, and re-parent to a hidden frame so an unexpected Show() stays invisible. Out of combat only; each step
-- is guarded. Nothing here is undone at runtime (no OnDisable).

local FRAMES = { buffs = "BuffFrame", debuffs = "DebuffFrame" }

local hidden

local function hiddenParent()
    if not hidden then
        hidden = CreateFrame("Frame", "ZenialUIAurasHiddenParent")
        hidden:Hide()
    end
    return hidden
end

local function silence(name)
    local frame = _G[name]
    if type(frame) ~= "table" then
        return false
    end
    C.guard("auras.blizzard.events." .. name, frame.UnregisterAllEvents, frame)
    C.guard("auras.blizzard.hide." .. name, frame.Hide, frame)
    C.guard("auras.blizzard.parent." .. name, frame.SetParent, frame, hiddenParent())
    return true
end

local done = {}

-- kind: "buffs" or "debuffs". True when the frame was silenced now; false when it does not exist (yet), was
-- done before, or waits for the end of combat.
function Auras.DisableBlizzard(kind)
    local name = FRAMES[kind]
    if not name or done[kind] then
        return false
    end
    if C.inCombat() then
        E.AfterCombat("zui_auras_blizzard_" .. kind, function()
            Auras.DisableBlizzard(kind)
        end)
        return false
    end
    if silence(name) then
        done[kind] = true
        return true
    end
    return false
end

function Auras.BlizzardDisabled(kind)
    return done[kind] == true
end
