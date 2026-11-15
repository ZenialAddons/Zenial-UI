local ADDON, ns = ...

local C, E = ns.C, ns.E

-- The one way ZenialUI silences a Blizzard frame. Edit Mode manages most of these frames and replaces their `Hide`
-- (Blizzard_EditMode/Shared/EditModeSystemTemplates.lua: HideOverride, and for the action bars Blizzard_ActionBar/
-- Shared/ActionBar.lua: EditModeActionBarMixin:HideOverride); the original is kept as `HideBase`. Calling the
-- override from addon code writes Blizzard's state from tainted code, so a frame with a `HideBase` is hidden through
-- that and `Hide` is never called. Out of combat only; every step is guarded under the caller's key prefix
-- (<key>.events, <key>.parent, <key>.hide, each followed by .<opts.name> when a name is given).
local Blizz = {}
ns.Blizz = Blizz

local type, pairs = type, pairs

local hidden
local function hiddenParent()
    if not hidden then
        hidden = CreateFrame("Frame", "ZenialUIHiddenParent")
        hidden:Hide()
    end
    return hidden
end

-- frame -> { key = prefix } for every silenced frame; `moved` lists the frames that were put under the hidden frame.
local silenced, moved = {}, {}

function Blizz.IsSilenced(frame)
    return silenced[frame] ~= nil
end

-- opts.name        appended to every guard key, so one prefix serves several frames
-- opts.keepEvents  leave the frame's events alone
-- opts.keepParent  do not re-parent (the status tracking manager: Edit Mode anchors hang on it); the frame is hidden
--                  with `Hide` (or `HideBase`)
-- Returns true when the frame was silenced now.
function Blizz.Silence(frame, key, opts)
    if type(frame) ~= "table" then
        return false
    end
    opts = opts or {}
    local tail = opts.name and ("." .. opts.name) or ""
    if C.inCombat() then
        C.LogFailure(key .. ".combat" .. tail, "Blizz.Silence refused in combat")
        return false
    end
    if not opts.keepEvents and type(frame.UnregisterAllEvents) == "function" then
        C.guard(key .. ".events" .. tail, frame.UnregisterAllEvents, frame)
    end
    local reparented = false
    if not opts.keepParent and type(frame.SetParent) == "function" then
        C.guard(key .. ".parent" .. tail, frame.SetParent, frame, hiddenParent())
        reparented = true
        if not moved[frame] then
            moved[frame] = true
            moved[#moved + 1] = frame
        end
    end
    if type(frame.HideBase) == "function" then
        C.guard(key .. ".hide" .. tail, frame.HideBase, frame)
    elseif not reparented and type(frame.Hide) == "function" then
        -- no Edit Mode override and still visible through its parent: the plain widget method
        C.guard(key .. ".hide" .. tail, frame.Hide, frame)
    end
    silenced[frame] = { key = key, tail = tail }
    return true
end

-- Edit Mode can put a silenced frame back under UIParent (ApplySystemAnchor / BreakFromFrameManager). The parent is
-- applied again out of combat; no Edit Mode function is called.
local function reapply()
    for i = 1, #moved do
        local frame = moved[i]
        local rec = silenced[frame]
        if rec and type(frame.GetParent) == "function" and type(frame.SetParent) == "function"
            and frame:GetParent() ~= hidden then
            C.guard(rec.key .. ".parent" .. rec.tail, frame.SetParent, frame, hiddenParent())
        end
    end
end

function Blizz.Reapply()
    if #moved == 0 then
        return
    end
    E.AfterCombat("zui_blizz_reparent", reapply)
end

local registered = false

-- Registers the Edit Mode callback once; EventRegistry:RegisterCallback(event, func, owner).
local function register()
    if registered or type(EventRegistry) ~= "table" or type(EventRegistry.RegisterCallback) ~= "function" then
        return
    end
    registered = C.guard("blizz.editmode", function()
        EventRegistry:RegisterCallback("EditMode.Exit", Blizz.Reapply, "ZenialUIBlizzard")
        return true
    end) == true
end
Blizz.Register = register

E.On("PLAYER_ENTERING_WORLD", function()
    register()
    Blizz.Reapply()
end, "blizzard")
register()
