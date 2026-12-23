local ADDON, ns = ...

local C, E, CD = ns.C, ns.E, ns.CD

local ipairs, type = ipairs, type

-- Hides Blizzard's own cooldown bars (the viewers Essential and Utility; not the CVar) while the
-- setting modules.cooldowns.hideBlizzard is on and the module runs. The buff viewers (BuffIconCooldownViewer,
-- BuffBarCooldownViewer) go with it only while the matching element of ours (CD.TrackedEl) is on and shows every one of
-- its entries (TE.Covers: set up in its container; a failed setup leaves Blizzard's viewer in place); they are not part of
-- State and Pending, which answer for Essential and Utility alone. The veil (ns.Blizz.Veil) leaves the frames running, so
-- they keep their data; only alpha and mouse change. Applied out of combat only; the module's OnDisable gives the bars back.
local BB = {}
CD.BlizzBars = BB

local FRAMES = { "EssentialCooldownViewer", "UtilityCooldownViewer" }
local EXTRA = { { "BuffIconCooldownViewer", "buffs" }, { "BuffBarCooldownViewer", "bars" } }
local veiled = {}    -- the buff viewers this file veiled (only these are given back)
local KEY_APPLY, KEY_GUARD = "zui_cooldowns_blizzbars", "cooldowns.blizzbars"

local function frames()
    local out = {}
    for _, name in ipairs(FRAMES) do
        local frame = _G[name]
        if type(frame) == "table" then
            out[#out + 1] = frame
        end
    end
    return out
end

-- The client's switch for the manager ("0": off). Unknown counts as on.
local function viewerEnabled()
    local get = type(C_CVar) == "table" and C_CVar.GetCVar or GetCVar
    if type(get) ~= "function" then
        return true
    end
    local ok, value = pcall(get, "cooldownViewerEnabled")
    return not (ok and (value == "0" or value == 0 or value == false))
end

-- True when the setting asks for hidden bars and the module is running.
function BB.Wanted()
    local root = CD.Root()
    local module = ns.Cooldowns
    local state = module and module.State and module.State()
    return root ~= nil and root.hideBlizzard == true and state ~= nil and state.active == true
end

-- "missing": no bars to hide (the frames are absent or the manager is switched off), "shown", "hidden".
function BB.State()
    local list = frames()
    if #list == 0 or not viewerEnabled() then
        return "missing"
    end
    for _, frame in ipairs(list) do
        if not ns.Blizz.IsVeiled(frame) then
            return "shown"
        end
    end
    return "hidden"
end

-- True while the bars are not yet as the setting wants them (it follows after combat).
function BB.Pending()
    local state = BB.State()
    if state == "missing" then
        return false
    end
    return BB.Wanted() ~= (state == "hidden")
end

local function apply()
    local want = BB.Wanted()
    for _, frame in ipairs(frames()) do
        if want then
            ns.Blizz.Veil(frame, KEY_GUARD)
        elseif ns.Blizz.IsVeiled(frame) then
            ns.Blizz.Unveil(frame)
        end
    end
    local elements = CD.TrackedEl
    for _, extra in ipairs(EXTRA) do
        local frame = _G[extra[1]]
        if type(frame) == "table" then
            if want and elements and elements.Covers(extra[2]) then
                ns.Blizz.Veil(frame, KEY_GUARD)
                veiled[frame] = true
            elseif veiled[frame] then
                veiled[frame] = nil
                if ns.Blizz.IsVeiled(frame) then
                    ns.Blizz.Unveil(frame)
                end
            end
        end
    end
end

-- Brings the bars in line with the setting (at once out of combat, else after combat).
function BB.Sync()
    E.AfterCombat(KEY_APPLY, apply)
end
