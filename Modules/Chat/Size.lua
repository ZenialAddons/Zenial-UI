local ADDON, ns = ...

local C, E, DB = ns.C, ns.E, ns.DB
local CH = ns.Chat

local type, math = type, math

-- Size of the main chat window (ChatFrame1): width and height beyond the client's limit, and a smaller height in combat.
-- This is the one approved exception to "the module never resizes a window". Width, height and combat height are 0 by
-- default, which means "leave the window as the client and the player have it": nothing happens until a slider is moved.
-- Only post-hooks (hooksecurefunc); no client function is replaced. Chat windows are not protected, so the height may
-- change in combat. Width and position stay as set, except that the window is kept on the screen.
local SECONDS = 0.2     -- the smooth change of the size
local MARGIN = 40       -- space kept above the window: its tab, and the pixel strip at the top left of the screen
local MIN_W, MIN_H = 150, 100

local S = { fight = false, applying = false, dragging = false, hooked = false }
CH.size = S

local function window()
    local f = _G.ChatFrame1
    return type(f) == "table" and f or nil
end

local function screen()
    local p = _G.UIParent
    return p:GetWidth(), p:GetHeight()
end

local function num(v)
    return type(v) == "number" and v or nil
end

-- the client's own minimum, never lower than a usable window
local function minimum(f)
    local minW, minH
    if type(f.GetResizeBounds) == "function" then
        minW, minH = f:GetResizeBounds()
    elseif type(f.GetMinResize) == "function" then
        minW, minH = f:GetMinResize()
    end
    return math.max(MIN_W, num(minW) or 0), math.max(MIN_H, num(minH) or 0)
end

local function clampHeight(f, h)
    local _, sh = screen()
    local _, minH = minimum(f)
    local top = sh - MARGIN
    local point = f.GetPoint and f:GetPoint(1)
    local bottom = type(f.GetBottom) == "function" and num(f:GetBottom())
    -- a window that hangs from its top grows downwards: nothing reaches the screen top
    if bottom and not (type(point) == "string" and point:find("TOP")) then
        top = top - bottom
    end
    return math.max(minH, math.min(top, h))
end

local function clampWidth(f, w)
    local sw = screen()
    local minW = minimum(f)
    local room = sw
    local left = type(f.GetLeft) == "function" and num(f:GetLeft())
    local point = f.GetPoint and f:GetPoint(1)
    if left and not (type(point) == "string" and point:find("RIGHT")) then
        room = sw - left
    end
    return math.max(minW, math.min(room, w))
end

local function managed(cfg)
    return cfg.height > 0 or cfg.combatHeight > 0 or cfg.width > 0
end

-- The client limits a hand resize; with the feature in use the limit is lifted to the screen.
local function raiseBounds(f, cfg)
    if not managed(cfg) then
        return
    end
    local sw, sh = screen()
    if type(f.GetResizeBounds) == "function" and type(f.SetResizeBounds) == "function" then
        local minW, minH, maxW, maxH = f:GetResizeBounds()
        if (num(maxW) and maxW < sw) or (num(maxH) and maxH < sh) then
            f:SetResizeBounds(minW, minH, num(maxW) and math.max(maxW, sw) or maxW, num(maxH) and math.max(maxH, sh) or maxH)
        end
    elseif type(f.GetMaxResize) == "function" and type(f.SetMaxResize) == "function" then
        local maxW, maxH = f:GetMaxResize()
        if (num(maxW) and maxW < sw) or (num(maxH) and maxH < sh) then
            f:SetMaxResize(num(maxW) and math.max(maxW, sw) or maxW, num(maxH) and math.max(maxH, sh) or maxH)
        end
    end
end

-- The height wanted now (nil: leave it).
local function wantedHeight(cfg)
    if S.fight and cfg.combatHeight > 0 then
        return cfg.combatHeight
    end
    if cfg.height > 0 then
        return cfg.height
    end
    return S.base -- no normal height set: back to what the window had before the combat
end

local function put(f, w, h)
    S.applying = true
    if w then
        f:SetWidth(w)
        S.lastW = w
    end
    if h then
        f:SetHeight(h)
        S.lastH = h
    end
    S.applying = false
end

local function stopAnim()
    S.anim = nil
    if S.driver then
        S.driver:Hide()
    end
end

local function step(_, elapsed)
    local a, f = S.anim, window()
    if not a or not f then
        stopAnim()
        return
    end
    a.t = a.t + elapsed / SECONDS
    if a.t >= 1 then
        local w, h = a.w1, a.h1
        stopAnim()
        put(f, w, h)
        return
    end
    local k = a.t * (2 - a.t) -- ease out
    put(f, a.w1 and a.w0 + (a.w1 - a.w0) * k, a.h1 and a.h0 + (a.h1 - a.h0) * k)
end

-- animated: a short smooth change, unless the animation level is off.
function CH.ApplySize(animated)
    local cfg, f = CH.Active(), window()
    if not cfg or not f or S.dragging or S.saving then
        return
    end
    -- the windows are not protected; should the client ever protect this one, it is left alone in combat
    if (S.fight or C.inCombat()) and type(f.IsProtected) == "function" and f:IsProtected() then
        return
    end
    raiseBounds(f, cfg)
    local h = wantedHeight(cfg)
    h = h and clampHeight(f, h)
    local w = cfg.width > 0 and clampWidth(f, cfg.width) or nil
    local w0, h0 = f:GetWidth(), f:GetHeight()
    if w and math.abs(w - w0) < 0.5 then w = nil end
    if h and math.abs(h - h0) < 0.5 then h = nil end
    if not w and not h then
        stopAnim()
        return
    end
    if animated and ns.Perf.k.animLevel > 0 and type(f.SetHeight) == "function" then
        S.anim = { t = 0, w0 = w0, h0 = h0, w1 = w, h1 = h }
        if not S.driver then
            S.driver = _G.CreateFrame("Frame")
            S.driver:SetScript("OnUpdate", step)
        end
        S.driver:Show()
        return
    end
    stopAnim()
    put(f, w, h)
end

-- A hand resize (the client saves the window afterwards) becomes the new setting.
local function saved(frame)
    local cfg, f = CH.Active(), window()
    if not cfg or frame ~= f or S.applying or S.anim or S.fight or C.inCombat() then
        return
    end
    local h, w = math.floor(f:GetHeight() + 0.5), math.floor(f:GetWidth() + 0.5)
    S.saving = true -- both settings first: the change of one must not put the other back
    if cfg.height > 0 and math.abs(f:GetHeight() - (S.lastH or cfg.height)) >= 1 then
        S.lastH = f:GetHeight()
        DB.Set("modules.chat.height", h)
    end
    if cfg.width > 0 and math.abs(f:GetWidth() - (S.lastW or cfg.width)) >= 1 then
        S.lastW = f:GetWidth()
        DB.Set("modules.chat.width", w)
    end
    S.saving = false
end

local function restored(frame)
    if CH.Active() and frame == window() then
        CH.ApplySize(false)
    end
end

local function fightChanged(on)
    local cfg, f = CH.Active(), window()
    S.fight = on
    if not cfg or not f then
        return
    end
    if on and cfg.height == 0 and cfg.combatHeight > 0 then
        S.base = f:GetHeight()
    end
    CH.ApplySize(true)
    if not on then
        S.base = nil
    end
end

local function hook(name, key, fn)
    if type(_G[name]) == "function" then
        C.guard("chat.size." .. key, function()
            _G.hooksecurefunc(name, fn)
            return true
        end)
    end
end

-- The hand resize: no change while the player drags; afterwards the window is put right at once if the combat decided.
local function watchResizeButton(f)
    local b = _G.ChatFrame1ResizeButton or f.ResizeButton or f.resizeButton
    if type(b) ~= "table" or type(b.HookScript) ~= "function" then
        return
    end
    C.guard("chat.size.button", function()
        b:HookScript("OnMouseDown", function() S.dragging = true end)
        b:HookScript("OnMouseUp", function()
            S.dragging = false
            E.NextFrame("zui_chat_size", function() CH.ApplySize(false) end)
        end)
    end)
end

function CH.SizeEnable(M)
    local f = window()
    if not f then
        return
    end
    if not S.hooked then
        S.hooked = true
        hook("FCF_SavePositionAndDimensions", "save", saved)
        hook("FCF_RestorePositionAndDimensions", "restore", restored)
        local edit = _G.EditModeManagerFrame
        if type(edit) == "table" and type(edit.ExitEditMode) == "function" then
            C.guard("chat.size.edit", function()
                _G.hooksecurefunc(edit, "ExitEditMode", function() CH.ApplySize(false) end)
            end)
        end
        watchResizeButton(f)
    end
    S.fight = C.fighting() or C.inCombat()
    M:On("PLAYER_REGEN_DISABLED", function() fightChanged(true) end)
    M:On("PLAYER_REGEN_ENABLED", function() fightChanged(false) end)
    M:On("PLAYER_ENTERING_WORLD", function() CH.ApplySize(false) end)
    M:On("DISPLAY_SIZE_CHANGED", function() CH.ApplySize(false) end)
    M:On("UI_SCALE_CHANGED", function() CH.ApplySize(false) end)
    CH.ApplySize(false)
end
