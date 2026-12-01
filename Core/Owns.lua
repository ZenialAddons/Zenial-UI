local ADDON, ns = ...

local C, E = ns.C, ns.E

local type, pcall, pairs = type, pcall, pairs

-- Public question "does ZENIAL UI run this feature itself?" for other addons (ZENIAL Crit hands its parts over when the
-- answer is true). Features are registered by the modules that own them: ns.Owns.Register("critTexts", function() ... end).
--   ZenialUI.Owns(feature) -> boolean   false before the login start and for features nobody registered
--   ZenialUI.OnOwnsChanged(fn)          fn() is called without arguments after the answer of any feature changed
--   ZenialUI.OwnsVersion = 1
local Owns = {}
ns.Owns = Owns

local features = {} -- name -> { fn = isOwned, last = boolean }
local subs = {}     -- callbacks in subscription order
local logged = 0

local function started()
    return ns.Modules ~= nil and ns.Modules.started == true
end

local function evaluate(entry)
    local ok, value = pcall(entry.fn)
    return ok and value == true
end

function Owns.Register(feature, fnIsOwned)
    if type(feature) ~= "string" or type(fnIsOwned) ~= "function" then
        return false
    end
    features[feature] = { fn = fnIsOwned, last = started() and evaluate({ fn = fnIsOwned }) or false }
    return true
end

function Owns.Get(feature)
    local entry = type(feature) == "string" and features[feature] or nil
    if entry == nil or not started() then
        return false
    end
    return evaluate(entry)
end

-- Recomputes every feature; the callbacks run once when at least one answer differs from the last one given out.
function Owns.Changed()
    local any = false
    local on = started()
    for _, entry in pairs(features) do
        local now = on and evaluate(entry) or false
        if now ~= entry.last then
            entry.last = now
            any = true
        end
    end
    if not any then
        return false
    end
    local copy = {}
    for i = 1, #subs do
        copy[i] = subs[i]
    end
    for i = 1, #copy do
        local ok, err = pcall(copy[i])
        if not ok and logged < 3 then
            logged = logged + 1
            pcall(C.LogFailure, "owns.callback", err)
        end
    end
    return true
end

local function recompute()
    Owns.Changed()
end
E.On("ZUI_MODULE_STATE", recompute, "owns")
E.On("ZUI_SETTING_CHANGED", recompute, "owns")
E.On("ZUI_PROFILE_CHANGED", recompute, "owns")

ZenialUI.OwnsVersion = 1

function ZenialUI.Owns(feature)
    return Owns.Get(feature)
end

function ZenialUI.OnOwnsChanged(fn)
    if type(fn) ~= "function" then
        return false
    end
    subs[#subs + 1] = fn
    return true
end
