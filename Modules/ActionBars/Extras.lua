local ADDON, ns = ...

local C, E, AB = ns.C, ns.E, ns.AB

-- What the micro menu, the bag bar and the totem bar share (MicroMenu.lua, BagBar.lua, TotemBar.lua). Each of them is
-- Blizzard's own set of frames: nothing is created for them, their buttons are only gathered under a layout holder
-- (micro menu, bag bar) or the frame is only anchored to it (totem bar). An element is registered here with
--   el.apply()         brings the frames in line with the settings, out of combat; also takes everything back when
--                      the element is off, the module is passive or the frames are missing
--   el.release()       takes everything back (self-check failed)
--   el.relayout()      the scale changed (optional)
--   el.onLayout()      the layout changed (optional)
--   el.theme()         the theme changed (optional)
--   el.events(module)  registers the events the element needs (optional)
-- and keeps `active`, `holder` and `hovered`. The work on Blizzard's frames waits for the end of combat.
AB.extras = {}

function AB.RegisterExtra(key, el)
    el.key = key
    el.hooked = setmetatable({}, { __mode = "k" })
    AB.extras[key] = el
    return el
end

-- The layout item of an element; registering it again reports a new size.
function AB.ExtraSpec(key, w, h, protected)
    local place = AB.EXTRA_PLACE[key]
    return {
        title = AB.ExtraTitle(key), group = "actionbars", size = { w, h },
        default = { point = place.point, anchor = place.anchor, x = place.x, y = place.y },
        protected = protected == true,
    }
end

-- Applying -----------------------------------------------------------------------------------------------------------

-- Out of combat only (callers go through AB.Defer or E.AfterCombat).
function AB.ApplyExtraAll()
    for i = 1, #AB.EXTRA_KEYS do
        local el = AB.extras[AB.EXTRA_KEYS[i]]
        if el then
            el.apply()
        end
    end
end

function AB.TeardownExtras()
    for i = 1, #AB.EXTRA_KEYS do
        local el = AB.extras[AB.EXTRA_KEYS[i]]
        if el then
            el.release()
        end
    end
end

-- The scale changed: sizes snap to the physical grid again. Out of combat only.
function AB.ExtraRelayout()
    for i = 1, #AB.EXTRA_KEYS do
        local el = AB.extras[AB.EXTRA_KEYS[i]]
        if el and el.active and el.relayout then
            el.relayout()
        end
    end
end

-- The layout changed (a new place or scale of a holder): the elements that follow the holder from outside re-apply.
-- Out of combat only.
function AB.ExtraLayoutChanged()
    for i = 1, #AB.EXTRA_KEYS do
        local el = AB.extras[AB.EXTRA_KEYS[i]]
        if el and el.active and el.onLayout then
            el.onLayout()
        end
    end
end

function AB.ExtraTheme()
    for i = 1, #AB.EXTRA_KEYS do
        local el = AB.extras[AB.EXTRA_KEYS[i]]
        if el and el.theme then
            el.theme()
        end
    end
end

-- A setting of one element changed (`opt` nil: all of them). The visibility only fades, which is allowed in
-- combat; everything else waits for the end of it.
function AB.ExtraSetting(key, opt)
    local el = AB.extras[key]
    if not el then
        return
    end
    if opt == "visibility" then
        AB.ExtraAlpha(el)
    else
        AB.Defer("zui_ab_extra_" .. key, el.apply)
    end
end

function AB.ExtraSettingAll()
    for i = 1, #AB.EXTRA_KEYS do
        AB.ExtraSetting(AB.EXTRA_KEYS[i], nil)
    end
end

-- Visibility ---------------------------------------------------------------------------------------------------------------

-- The alpha of the holder follows the choice (ns.Visibility, Core/Visibility.lua). Alpha is not protected: allowed in
-- combat. The mouse is reported from the buttons (enter and leave), not polled.
local function visibilityOf(el)
    local cfg = AB.Cfg(el.key)
    if el.active and cfg and type(cfg.visibility) == "string" then
        return cfg.visibility
    end
    return "always"
end

local function isPreview()
    return AB.preview == true
end

function AB.ExtraAlpha(el)
    local holder = el.holder
    if not holder then
        return
    end
    local id = "actionbars." .. el.key
    if not el.hovered and ns.Visibility.IsHovered(id) then
        ns.Visibility.Hover(id, false) -- the element let go of the mouse (released)
    end
    if el.visFrame ~= holder then
        el.visFrame = holder
        el.visRead = el.visRead or function()
            return visibilityOf(el)
        end
        ns.Visibility.Attach(id, { frame = holder, read = el.visRead, push = true, preview = isPreview })
    else
        ns.Visibility.Refresh(id)
    end
end

function AB.ExtraAlphaAll()
    for i = 1, #AB.EXTRA_KEYS do
        local el = AB.extras[AB.EXTRA_KEYS[i]]
        if el and el.holder then
            AB.ExtraAlpha(el)
        end
    end
end

local function mouseOver(frame)
    return frame:IsMouseOver() == true
end

-- Moving from one button to the next fires leave and enter in one frame: the check waits for the next frame.
local function leavePass()
    for i = 1, #AB.EXTRA_KEYS do
        local el = AB.extras[AB.EXTRA_KEYS[i]]
        if el and el.hovered and not C.guard("actionbars.extra.mouse", mouseOver, el.holder) then
            el.hovered = false
            ns.Visibility.Hover("actionbars." .. el.key, false)
        end
    end
end

-- Enter and leave of a Blizzard button count as the mouse being on the element (post-hooks, once per button).
function AB.ExtraHook(el, button)
    if el.hooked[button] or type(button.HookScript) ~= "function" then
        return
    end
    el.hooked[button] = true
    C.guard("actionbars." .. el.key .. ".hover", function()
        button:HookScript("OnEnter", function()
            if el.active and not el.hovered then
                el.hovered = true
                ns.Visibility.Hover("actionbars." .. el.key, true)
            end
        end)
        button:HookScript("OnLeave", function()
            if el.active and el.hovered then
                E.NextFrame("zui_ab_extra_leave", leavePass)
            end
        end)
        return true
    end)
end

-- Events -----------------------------------------------------------------------------------------------------------------------

function AB.RegisterExtraEvents(module)
    for i = 1, #AB.EXTRA_KEYS do
        local el = AB.extras[AB.EXTRA_KEYS[i]]
        if el and el.events then
            el.events(module)
        end
    end
end
