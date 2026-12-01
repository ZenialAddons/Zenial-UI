local ADDON, ns = ...

local L = ns.L
local DT = ns.DT

-- Crit, heal crit and kill texts of the damage text module (settings: modules.damagetext.texts.*). The look and the motion are the
-- shared text engine (ns.CombatText); the signals are ns.CombatEvents. This file holds the settings side: the text lists, the places,
-- the situations, the layout item of the fixed place, the preview and the switch-on lifecycle. The engine and the events are held
-- only while the module runs and the master switch is on, so switching the module on alone changes nothing visible.
local T = {}
DT.Texts = T

local OWNER = "damagetext.texts"
local LAYOUT_ID = "crittexts"
local MAX_LINES, MAX_CHARS = 20, 40
local PLATE_FACTOR = 0.6 -- Crit's base size of a text on a plate; the plate size setting multiplies it
local INTENSITY = 2
local KINDS = { "crit", "heal", "kill" }
local PLACE = { point = "CENTER", anchor = "screen", x = 0, y = 160 }

local started = false
local holder

function T.Cfg()
    local cfg = DT.Active()
    local texts = cfg and cfg.texts
    return type(texts) == "table" and texts or nil
end

-- True while the module runs and the master switch is on.
function T.Wanted()
    local texts = T.Cfg()
    return texts ~= nil and texts.enabled == true
end

-- The lines of a text list: separated by line breaks (a "/" inside a line stays part of the text); a text without a line break
-- is the old way of writing it and is separated by "/". Trimmed, empty ones dropped, at most 20 lines of 40 characters.
function T.Split(text)
    local out = {}
    if type(text) ~= "string" then
        return out
    end
    local pattern = "[^/]+"
    if string.find(text, "\n", 1, true) then
        text = string.gsub(text, "\r", "")
        pattern = "[^\n]+"
    end
    for part in string.gmatch(text, pattern) do
        local line = string.match(part, "^%s*(.-)%s*$")
        if line ~= "" then
            local chars, bytes = 0, 0
            for char in string.gmatch(line, "[^\128-\191][\128-\191]*") do
                if chars >= MAX_CHARS then
                    break
                end
                chars = chars + 1
                bytes = bytes + #char
            end
            out[#out + 1] = string.sub(line, 1, bytes)
            if #out >= MAX_LINES then
                break
            end
        end
    end
    return out
end

-- One line of the list of a kind at random; an empty list uses the default list.
local function pick(kind, set)
    local list = T.Split(set.text)
    if #list == 0 then
        list = T.Split(DT.defaults.texts[kind].text)
    end
    if #list == 0 then
        return nil
    end
    return list[math.random(#list)]
end

-- The layout item of the fixed place (a holder the texts are centred on).
local function ensureHolder()
    if holder then
        return holder
    end
    -- registered only while the feature is wanted; stays registered until /reload after switching off (like other modules)
    holder = ns.Layout.Register(LAYOUT_ID, {
        title = L("Krit- und Kill-Texte", "Crit and kill texts"), group = "combat",
        size = { 240, 60 },
        default = { point = PLACE.point, anchor = PLACE.anchor, x = PLACE.x, y = PLACE.y },
        resizable = false,
        scalable = false,
        protected = false,
    })
    return holder
end

-- world, dungeon, raid or pvp, as Crit tells them apart
local SITUATION = { party = "dungeon", scenario = "dungeon", raid = "raid", pvp = "pvp", arena = "pvp" }

local function situationAllowed(texts)
    local ok, _, instanceType = pcall(IsInInstance)
    local key = ok and SITUATION[instanceType] or "world"
    return texts[key] ~= false
end

local function clamp(value, lo, hi, default)
    if type(value) ~= "number" or value ~= value then
        return default
    end
    return math.max(lo, math.min(hi, value))
end

local function options(texts, kind, set, fixed, event)
    local plate = not fixed
    local opts = {
        text = nil,
        font = set.font, color = set.color, color2 = set.color2, gradient = set.gradient == true,
        anim = set.anim, duration = clamp(set.duration, 0.4, 3, 0.85), alpha = clamp(set.alpha, 0.2, 1, 1), intensity = INTENSITY,
        maxEffects = math.floor(clamp(texts.maxEffects, 1, 6, 3)), spacing = clamp(texts.spacing, 0, 120, 60), combine = texts.combine == true,
    }
    if kind == "kill" then
        opts.flash = set.flash == true
    end
    if plate then
        opts.mode = "nameplate"
        opts.size = clamp(set.size, 0.5, 3, 1) * PLATE_FACTOR * clamp(texts.plateSize, 0.6, 4.2, 1)
        opts.guid = event.guid
        opts.unit = event.unit
    else
        opts.mode = "fixed"
        opts.size = clamp(set.size, 0.5, 3, 1)
        if holder then
            opts.anchor, opts.x, opts.y = holder, 0, 0
        else
            -- no layout item (preview before the feature is on): the default place on the screen
            opts.anchor, opts.x, opts.y = UIParent, PLACE.x, PLACE.y
        end
    end
    return opts
end

local function onEvent(event)
    local texts = T.Cfg()
    if texts == nil or texts.enabled ~= true or type(event) ~= "table" then
        return
    end
    local kind = event.kind
    local set = (kind == "crit" or kind == "heal" or kind == "kill") and texts[kind]
    if type(set) ~= "table" or set.show ~= true or not situationAllowed(texts) then
        return
    end
    if kind == "kill" then
        -- a kill streak step may stand in for the kill text (the streak module answers; absent or failing: show the text)
        local ks = ns.KillStreak
        if ks and ks.ReplacesKill then
            local ok, replaced = pcall(ks.ReplacesKill, event.guid)
            if ok and replaced then
                return
            end
        end
        -- the streak is still in Crit (ours does not run): Crit answers for its own step
        if not (ks and ks.running == true) then
            local crit = _G.ZenialCrit
            if type(crit) == "table" and type(crit.StreakReplacesKill) == "function" then
                local ok, replaced = pcall(crit.StreakReplacesKill, event.guid)
                if ok and replaced == true then
                    return
                end
            end
        end
    end
    local text = pick(kind, set)
    if not text then
        return
    end
    -- a heal crit always uses the fixed place (as in Crit), also in plate mode
    local fixed = texts.place == "fixed" or kind == "heal"
    if fixed and ns.Layout.IsHidden(LAYOUT_ID) then
        return -- the fixed place is hidden in the active layout
    end
    local opts = options(texts, kind, set, fixed, event)
    opts.text = text
    ns.CombatText.Show(kind, opts)
end

-- Starts or stops the engine, the events and the layout item to match module and master switch.
function T.Sync()
    local want = T.Wanted()
    if want and not started then
        started = true
        ns.CombatText.Acquire(OWNER)
        ns.CombatEvents.Subscribe(OWNER, onEvent)
        ensureHolder()
    elseif not want and started then
        started = false
        ns.CombatEvents.Unsubscribe(OWNER)
        ns.CombatText.Release(OWNER)
    end
    ns.Owns.Changed()
end

-- One crit, one heal crit and one kill text in the chosen style at the fixed place, whatever is switched on. Not in combat.
function T.Preview()
    if InCombatLockdown() then
        return false
    end
    local texts = DT.Cfg() and DT.Cfg().texts
    if type(texts) ~= "table" then
        return false
    end
    ns.CombatText.Clear()
    local shown = false
    for _, kind in ipairs(KINDS) do
        local set = texts[kind]
        local text = type(set) == "table" and pick(kind, set)
        if text then
            local opts = options(texts, kind, set, true, {})
            opts.text, opts.preview = text, true
            shown = ns.CombatText.Show(kind, opts) or shown
        end
    end
    return shown
end

ns.Owns.Register("critTexts", function()
    return T.Wanted()
end)
