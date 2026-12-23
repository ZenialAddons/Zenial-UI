local ADDON, ns = ...

local C, E, CD = ns.C, ns.E, ns.CD

local ipairs, type = ipairs, type

-- Hides Blizzard's own cooldown bars (the viewers Essential and Utility; not the CVar) while the
-- setting modules.cooldowns.hideBlizzard is on (the default), the module runs and a group that is switched on shows the
-- bar's list (`covered`): our icons stand in for the bar then. The buff viewers (BuffIconCooldownViewer,
-- BuffBarCooldownViewer) go with it only while the matching element of ours (CD.TrackedEl) is on and shows every one of
-- its entries (TE.Covers: set up in its container; a failed setup leaves Blizzard's viewer in place); they are not part of
-- State and Pending, which answer for Essential and Utility alone. The veil (ns.Blizz.Veil) leaves the frames running, so
-- they keep their data; only alpha and mouse change (and the alpha of the viewer's Edit Mode box, see veilBox). Applied out of
-- combat only; the module's OnDisable gives the bars back.
local BB = {}
CD.BlizzBars = BB

local FRAMES = { "EssentialCooldownViewer", "UtilityCooldownViewer" }
local SOURCE = { EssentialCooldownViewer = "essential", UtilityCooldownViewer = "utility" } -- the list each bar shows
local EXTRA = { { "BuffIconCooldownViewer", "buffs" }, { "BuffBarCooldownViewer", "bars" } }
local veiled = {}    -- the buff viewers this file veiled (only these are given back)
local boxes = {}     -- viewer -> the alpha its Edit Mode box had before the veil
local KEY_APPLY, KEY_GUARD = "zui_cooldowns_blizzbars", "cooldowns.blizzbars"

-- Edit Mode draws the box of a viewer (frame.Selection, EditModeSystemSelectionBaseTemplate) with ignoreParentAlpha, so the
-- veil's alpha 0 leaves the highlighted box and its label on screen over an invisible viewer. The veil already turns the
-- box's mouse off (it is a child), so it can be neither selected nor moved; its own alpha goes to 0 with the veil and back
-- with it. Blizzard never sets an alpha on the box; only the alpha of our own call changes, no Blizzard table is written.
local function veilBox(frame)
    local box = frame.Selection
    if type(box) ~= "table" or type(box.SetAlpha) ~= "function" or type(box.GetAlpha) ~= "function" then
        return
    end
    if boxes[frame] == nil then
        boxes[frame] = box:GetAlpha()
    end
    if box:GetAlpha() ~= 0 then
        C.guard(KEY_GUARD .. ".box", box.SetAlpha, box, 0)
    end
end

local function unveilBox(frame)
    local old = boxes[frame]
    if old == nil then
        return
    end
    boxes[frame] = nil
    local box = frame.Selection
    if type(box) == "table" and type(box.SetAlpha) == "function" then
        C.guard(KEY_GUARD .. ".box", box.SetAlpha, box, old)
    end
end

local function veil(frame)
    if ns.Blizz.Veil(frame, KEY_GUARD) then
        veilBox(frame)
        return true
    end
    return false
end

local function unveil(frame)
    if ns.Blizz.IsVeiled(frame) and not ns.Blizz.Unveil(frame) then
        return
    end
    unveilBox(frame)
end

-- True when a group that is switched on shows this list of Blizzard's: only then our icons stand in for Blizzard's bar. A
-- bar whose list no group shows (own lists everywhere) stays, the player would lose it without a replacement.
local function covered(source)
    for n = 1, CD.GROUPS do
        local cfg = CD.Cfg(n)
        if cfg and cfg.enabled == true and CD.Source(n) == source then
            return true
        end
    end
    return false
end
BB.Covered = covered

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

-- "missing": no bar to hide (the frames are absent, the manager is switched off, or no group shows a list of Blizzard's),
-- "shown": a bar that a group stands in for is visible, "hidden": every such bar is hidden.
function BB.State()
    if not viewerEnabled() then
        return "missing"
    end
    local any = false
    for _, name in ipairs(FRAMES) do
        local frame = _G[name]
        if type(frame) == "table" and covered(SOURCE[name]) then
            if not ns.Blizz.IsVeiled(frame) then
                return "shown"
            end
            any = true
        end
    end
    return any and "hidden" or "missing"
end

-- True while a bar is not yet as the setting wants it (it follows after combat).
function BB.Pending()
    if not viewerEnabled() then
        return false
    end
    local want = BB.Wanted()
    for _, name in ipairs(FRAMES) do
        local frame = _G[name]
        if type(frame) == "table" and (want and covered(SOURCE[name])) ~= ns.Blizz.IsVeiled(frame) then
            return true
        end
    end
    return false
end

local function apply()
    local want = BB.Wanted()
    for _, name in ipairs(FRAMES) do
        local frame = _G[name]
        if type(frame) == "table" then
            if want and covered(SOURCE[name]) then
                veil(frame)
            else
                unveil(frame)
            end
        end
    end
    local elements = CD.TrackedEl
    for _, extra in ipairs(EXTRA) do
        local frame = _G[extra[1]]
        if type(frame) == "table" then
            if want and elements and elements.Covers(extra[2]) then
                veil(frame)
                veiled[frame] = true
            elseif veiled[frame] then
                veiled[frame] = nil
                unveil(frame)
            end
        end
    end
end

-- Brings the bars in line with the setting (at once out of combat, else after combat).
function BB.Sync()
    E.AfterCombat(KEY_APPLY, apply)
end
