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

local type, pairs, ipairs, next = type, pairs, ipairs, next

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
-- Frames that were silenced softly (events off, alpha 0, mouse off) because they were shown. `soft` holds all of them,
-- `waiting` the ones that still have to be re-parented once they are hidden.
local soft, waiting = {}, {}

function Blizz.IsSilenced(frame)
    return silenced[frame] ~= nil
end

-- The one controlled exception to "never Hide": a silenced frame that sits under the hidden parent is invisible, so a plain
-- Hide runs no OnHide script and no Blizzard code; it only clears the frame's shown flag. Used when an own replacement
-- closes outside Blizzard's flow (the bags window closed with its X or ESC) and Blizzard's bookkeeping reads that flag
-- (IsAnyBagOpen, CloseAllBags). Does nothing for any other frame. Returns true when it hid the frame.
function Blizz.MarkHidden(frame)
    if not silenced[frame] or not hidden or type(frame.GetParent) ~= "function" or frame:GetParent() ~= hidden then
        return false
    end
    if type(frame.IsShown) ~= "function" or not frame:IsShown() then
        return false
    end
    -- an Edit Mode frame's Hide is Blizzard's override: its original (HideBase) instead, as in Silence
    local hide = type(frame.HideBase) == "function" and frame.HideBase or frame.Hide
    C.guard(silenced[frame].key .. ".markhidden" .. silenced[frame].tail, hide, frame)
    return not frame:IsShown()
end

local function markMoved(frame)
    if not moved[frame] then
        moved[frame] = true
        moved[#moved + 1] = frame
    end
end

-- Hiding a frame that sits in a layout container runs its OnHide in the caller's context: for Edit Mode systems
-- OnSystemHide -> ManagedFrameMixin.OnHide -> container:RemoveManagedFrame (Blizzard_ManagedFrameSystem/Shared/
-- ManagedFrameSystem.lua), which edits the container's showingFrames and lays it out, tainted. A frame that is shown
-- is therefore only silenced softly: events off, alpha 0, mouse off. It is neither re-parented nor hidden; the
-- re-parenting follows in Blizz.Retry once Blizzard has hidden it. A hidden frame fires no OnHide when it is moved.
local function softSilence(frame, key, tail, opts)
    if not opts.keepEvents and type(frame.UnregisterAllEvents) == "function" then
        C.guard(key .. ".events" .. tail, frame.UnregisterAllEvents, frame)
    end
    if type(frame.SetAlpha) == "function" then
        C.guard(key .. ".alpha" .. tail, frame.SetAlpha, frame, 0)
    end
    if type(frame.EnableMouse) == "function" then
        C.guard(key .. ".mouse" .. tail, frame.EnableMouse, frame, false)
    end
    if not soft[frame] then
        soft[frame] = true
        soft[#soft + 1] = frame
    end
    if not opts.keepParent and not waiting[frame] then
        waiting[frame] = true
        waiting[#waiting + 1] = frame
    end
end

local function shown(frame)
    return type(frame.IsShown) == "function" and frame:IsShown() == true
end

-- opts.name        appended to every guard key, so one prefix serves several frames
-- opts.keepEvents  leave the frame's events alone
-- opts.keepParent  do not re-parent (the status tracking manager: Edit Mode anchors hang on it); the frame is hidden
--                  with `Hide` (or `HideBase`). With opts.managed the frame is silenced softly for good.
-- opts.managed     the frame sits in a managed layout container (inherits a ManagedFrameTemplate). `HideBase` and
--                  `Hide` are never called: a shown frame is silenced softly and completed by Blizz.Retry, a hidden
--                  one is re-parented at once.
-- opts.defer       like managed for a frame that is no layout system but whose OnHide runs Blizzard layout code
--                  (children of a managed container): a shown frame is silenced softly and completed later.
-- Returns true when the frame was silenced now (softly or completely).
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
    local deferred = opts.managed or opts.defer
    if deferred and (shown(frame) or (opts.managed and opts.keepParent)) then
        softSilence(frame, key, tail, opts)
        silenced[frame] = { key = key, tail = tail }
        return true
    end
    -- what Blizz.Unsilence gives back: the parent and whether the frame was shown before (kept from the first call)
    local before = silenced[frame]
    local oldParent = before and before.parent
    local wasShown = before and before.wasShown
    if not before then
        oldParent = type(frame.GetParent) == "function" and frame:GetParent() or nil
        wasShown = shown(frame)
    end
    if not opts.keepEvents and type(frame.UnregisterAllEvents) == "function" then
        C.guard(key .. ".events" .. tail, frame.UnregisterAllEvents, frame)
    end
    local reparented = false
    if not opts.keepParent and type(frame.SetParent) == "function" then
        C.guard(key .. ".parent" .. tail, frame.SetParent, frame, hiddenParent())
        reparented = true
        markMoved(frame)
    end
    if opts.managed then
        -- hidden already: no hide call, a managed frame never gets one from here
    elseif type(frame.HideBase) == "function" then
        C.guard(key .. ".hide" .. tail, frame.HideBase, frame)
    elseif not reparented and type(frame.Hide) == "function" then
        -- no Edit Mode override and still visible through its parent: the plain widget method
        C.guard(key .. ".hide" .. tail, frame.Hide, frame)
    end
    silenced[frame] = { key = key, tail = tail, parent = oldParent, wasShown = wasShown, hard = reparented or nil }
    return true
end

-- Gives a completely silenced frame back (the replacement was switched off): the old parent again, shown again when it
-- was shown before. Its events stay off (only Blizzard's own code can register them again). A softly silenced frame
-- and one that was never silenced are left alone. Out of combat only. Returns true when the frame was given back.
function Blizz.Unsilence(frame)
    local rec = type(frame) == "table" and silenced[frame]
    if not rec or not rec.hard or soft[frame] or C.inCombat() then
        return false
    end
    silenced[frame] = nil
    if moved[frame] then
        moved[frame] = nil
        for i = #moved, 1, -1 do
            if moved[i] == frame then
                table.remove(moved, i)
                break
            end
        end
    end
    if type(rec.parent) == "table" and type(frame.SetParent) == "function" then
        C.guard(rec.key .. ".unparent" .. rec.tail, frame.SetParent, frame, rec.parent)
    end
    if rec.wasShown then
        -- ShowBase first: on Edit Mode frames Show is Blizzard's ShowOverride (taint, API_CAPABILITIES rule 11)
        local show = type(frame.ShowBase) == "function" and frame.ShowBase or type(frame.Show) == "function" and frame.Show
        if show then
            C.guard(rec.key .. ".unhide" .. rec.tail, show, frame)
        end
    end
    return true
end

-- Completes the soft silence: frames that Blizzard hid in the meantime are re-parented, the others stay invisible
-- (Blizzard code resets the alpha of managed frames: ManagedFrameContainerMixin:AnimInManagedFrames,
-- UpdateFrameAlphaState). Out of combat only.
local function retry()
    if #soft == 0 then
        return
    end
    for i = #waiting, 1, -1 do
        local frame = waiting[i]
        local rec = silenced[frame]
        if rec and not shown(frame) and type(frame.SetParent) == "function" then
            C.guard(rec.key .. ".parent" .. rec.tail, frame.SetParent, frame, hiddenParent())
            markMoved(frame)
            waiting[frame] = nil
            table.remove(waiting, i)
            soft[frame] = nil
            for j = #soft, 1, -1 do
                if soft[j] == frame then
                    table.remove(soft, j)
                    break
                end
            end
        end
    end
    for i = 1, #soft do
        local frame = soft[i]
        local rec = silenced[frame]
        if rec then
            if type(frame.GetAlpha) == "function" and frame:GetAlpha() ~= 0 then
                C.guard(rec.key .. ".alpha" .. rec.tail, frame.SetAlpha, frame, 0)
            end
            if type(frame.IsMouseEnabled) == "function" and frame:IsMouseEnabled() then
                C.guard(rec.key .. ".mouse" .. rec.tail, frame.EnableMouse, frame, false)
            end
        end
    end
end

-- Veiling ------------------------------------------------------------------------------------------------------------------
-- Makes a Blizzard frame invisible and unclickable without touching what runs behind it: alpha 0 and no mouse on the frame
-- and on its children (the item frames of a cooldown viewer). Events, parent, Show and Hide stay as they are, so the frame
-- keeps running and building its data; nothing is hooked by SetScript or HookScript. The old alpha and mouse state are
-- kept and given back by Unveil. Blizzard code may set the alpha again (SetAlpha, a layout pass): a post-hook on SetAlpha
-- and RefreshLayout veils the frame once more on the next frame (and out of combat). Out of combat only.
local veiled, veilBusy = {}, false

local function applyVeil(frame, rec)
    local key = rec.key
    veilBusy = true
    if type(frame.SetAlpha) == "function" and (type(frame.GetAlpha) ~= "function" or frame:GetAlpha() ~= 0) then
        C.guard(key .. ".alpha", frame.SetAlpha, frame, 0)
    end
    if type(frame.EnableMouse) == "function" and type(frame.IsMouseEnabled) == "function" and frame:IsMouseEnabled() then
        C.guard(key .. ".mouse", frame.EnableMouse, frame, false)
    end
    if type(frame.GetChildren) == "function" then
        local ok, kids = pcall(function()
            return { frame:GetChildren() }
        end)
        for i = 1, ok and #kids or 0 do
            local kid = kids[i]
            if type(kid) == "table" and type(kid.EnableMouse) == "function" and type(kid.IsMouseEnabled) == "function" then
                if rec.kids[kid] == nil then
                    rec.kids[kid] = kid:IsMouseEnabled() == true
                    rec.kidList[#rec.kidList + 1] = kid
                end
                if kid:IsMouseEnabled() then
                    C.guard(key .. ".mouse", kid.EnableMouse, kid, false)
                end
            end
        end
    end
    veilBusy = false
end

local function reveil()
    if C.inCombat() then
        return
    end
    for frame, rec in pairs(veiled) do
        applyVeil(frame, rec)
    end
end

-- Veils every veiled frame again. In combat only the alpha goes back to 0 at once (SetAlpha of these plain frames is
-- allowed there); the mouse follows when combat ends.
function Blizz.Reveil()
    if next(veiled) == nil then
        return
    end
    if C.inCombat() then
        veilBusy = true
        for frame, rec in pairs(veiled) do
            if type(frame.GetAlpha) ~= "function" or frame:GetAlpha() ~= 0 then
                C.guard(rec.key .. ".alpha", frame.SetAlpha, frame, 0)
            end
        end
        veilBusy = false
    end
    E.AfterCombat("zui_blizz_reveil", reveil)
end

local function onVeilReset()
    if not veilBusy and next(veiled) ~= nil then
        E.NextFrame("zui_blizz_reveil_hook", Blizz.Reveil)
    end
end

local function hookVeil(frame, rec)
    if rec.hooked or type(_G.hooksecurefunc) ~= "function" then
        return
    end
    rec.hooked = true
    for _, name in ipairs({ "SetAlpha", "RefreshLayout" }) do
        if type(frame[name]) == "function" then
            C.guard(rec.key .. ".hook", _G.hooksecurefunc, frame, name, function()
                if veiled[frame] then
                    onVeilReset()
                end
            end)
        end
    end
end

function Blizz.IsVeiled(frame)
    return veiled[frame] ~= nil
end

-- Returns true when the frame is veiled (now or already). key is the prefix of the guard keys.
function Blizz.Veil(frame, key)
    if type(frame) ~= "table" then
        return false
    end
    if C.inCombat() then
        C.LogFailure(key .. ".combat", "Blizz.Veil refused in combat")
        return false
    end
    local rec = veiled[frame]
    if not rec then
        rec = { key = key, kids = {}, kidList = {},
            alpha = type(frame.GetAlpha) == "function" and frame:GetAlpha() or 1,
            mouse = type(frame.IsMouseEnabled) == "function" and frame:IsMouseEnabled() == true }
        veiled[frame] = rec
        hookVeil(frame, rec)
    end
    applyVeil(frame, rec)
    return true
end

-- Gives a veiled frame its old alpha and mouse state back (the item frames too). Out of combat only.
function Blizz.Unveil(frame)
    local rec = type(frame) == "table" and veiled[frame]
    if not rec or C.inCombat() then
        return false
    end
    veiled[frame] = nil
    veilBusy = true
    if type(frame.SetAlpha) == "function" then
        C.guard(rec.key .. ".alpha", frame.SetAlpha, frame, rec.alpha)
    end
    if type(frame.EnableMouse) == "function" then
        C.guard(rec.key .. ".mouse", frame.EnableMouse, frame, rec.mouse)
    end
    for i = 1, #rec.kidList do
        local kid = rec.kidList[i]
        C.guard(rec.key .. ".mouse", kid.EnableMouse, kid, rec.kids[kid])
    end
    veilBusy = false
    return true
end

-- Modules call this at suitable moments (a cast ended, the pet changed); the plain triggers are wired below.
function Blizz.Retry()
    if #soft == 0 then
        return
    end
    E.AfterCombat("zui_blizz_retry", retry)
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
        EventRegistry:RegisterCallback("EditMode.Exit", function()
            Blizz.Reapply()
            Blizz.Retry()
            Blizz.Reveil()
        end, "ZenialUIBlizzard")
        return true
    end) == true
end
Blizz.Register = register

E.On("PLAYER_ENTERING_WORLD", function()
    register()
    Blizz.Reapply()
    Blizz.Retry()
    Blizz.Reveil()
end, "blizzard")
E.On("PLAYER_REGEN_ENABLED", function()
    Blizz.Retry()
    Blizz.Reveil()
end, "blizzard")
register()
