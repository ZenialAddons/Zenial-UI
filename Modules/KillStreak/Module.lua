local ADDON, ns = ...

local L = ns.L
local KS = ns.KS

-- The kill streak module. The kills come from ns.CombatEvents; a kill is processed once (counted, shown, sounded) and the answer is
-- kept for a moment, so that the kill text of Damage Text can ask ReplacesKill(guid) before or after this module has seen the same
-- kill. The text look and motion are the shared engine (ns.CombatText), the fixed place is a layout item that exists only while the
-- module runs.
local M = ns.Modules.New("killstreak", {
    title = L("Kill-Serie", "Kill streak"),
    desc = L("Text und Ton, wenn du kurz nacheinander mehrere Gegner besiegst.",
        "Text and sound when you defeat several enemies in quick succession."),
    group = "combat",
    default = false,
})
ns.KillStreakMod = M

local OWNER = "killstreak"
local LAYOUT_ID = "killstreak"
local PLACE = { point = "CENTER", anchor = "screen", x = 0, y = 220 }
local PLATE_FACTOR = 0.6 -- the base size of a text on a plate, as for the Damage Text texts
local INTENSITY = 2
local MEMO_TIME, MEMO_MAX = 10, 20
local DEFAULT_TEXTS = KS.defaults.texts

local state = { count = 0, last = nil } -- the streak
local memo = {} -- guid -> { at, replaced }
local holder
local started = false
local previewRun = 0

local function fail(key, err)
    ns.C.LogFailure("killstreak." .. key, err)
end

local function clamp(value, lo, hi, default)
    if type(value) ~= "number" or value ~= value then
        return default
    end
    return math.max(lo, math.min(hi, value))
end

-- The layout item of the fixed place (a holder the texts are centred on).
local function ensureHolder()
    if holder then
        return holder
    end
    holder = ns.Layout.Register(LAYOUT_ID, {
        title = L("Kill-Serie", "Kill streak"), group = "combat",
        size = { 300, 70 },
        default = { point = PLACE.point, anchor = PLACE.anchor, x = PLACE.x, y = PLACE.y },
        resizable = false,
        scalable = false,
        protected = false,
    })
    return holder
end

-- world, dungeon, raid or pvp
local SITUATION = { party = "dungeon", scenario = "dungeon", raid = "raid", pvp = "pvp", arena = "pvp" }

local function situationAllowed(cfg)
    local ok, _, instanceType = pcall(IsInInstance)
    local key = ok and SITUATION[instanceType] or "world"
    return cfg[key] ~= false
end

local function textList(cfg)
    local list = ns.DT.Texts.Split(cfg.texts)
    if #list == 0 then
        list = ns.DT.Texts.Split(DEFAULT_TEXTS)
    end
    return list
end

-- Shows the text of a step. Returns true when the engine drew it. A fixed place that is hidden in the active layout shows nothing.
local function showText(cfg, tier, guid, preview)
    local text = KS.TextFor(textList(cfg), tier)
    if not text then
        return false
    end
    local plate = cfg.place == "nameplate" and not preview and guid ~= nil
    if not plate and ns.Layout.IsHidden(LAYOUT_ID) and not preview then
        return false
    end
    local size = clamp(cfg.size, 0.5, 3, 1)
    local opts = {
        text = text, font = cfg.font, color = cfg.color, color2 = cfg.color2, gradient = cfg.gradient == true,
        anim = cfg.anim, duration = clamp(cfg.duration, 0.4, 3, 1.6), alpha = clamp(cfg.alpha, 0.2, 1, 1),
        intensity = INTENSITY, flash = cfg.flash == true, rank = 4,
        sizeFactor = cfg.escalate == true and KS.SizeFactor(tier) or nil,
        preview = preview == true,
    }
    if plate then
        opts.mode = "nameplate"
        opts.size = size * PLATE_FACTOR
        opts.guid = guid
    else
        opts.mode = "fixed"
        opts.size = size
        if holder then
            opts.anchor, opts.x, opts.y = holder, 0, 0
        else
            -- no layout item (preview before the module runs): the default place on the screen
            opts.anchor, opts.x, opts.y = UIParent, PLACE.x, PLACE.y
        end
    end
    return ns.CombatText.Show("streak", opts) == true
end

local function pruneMemo(now)
    local count = 0
    for guid, entry in pairs(memo) do
        if now - entry.at > MEMO_TIME or now < entry.at then
            memo[guid] = nil
        else
            count = count + 1
        end
    end
    if count > MEMO_MAX then
        memo = {}
    end
end

-- One kill: counts it and shows what the step has. Returns true when the step replaces the kill text. The answer is kept per
-- victim, so asking again (or the second of two callers) does not count the kill twice.
local function process(guid)
    local cfg = KS.Active()
    if cfg == nil or type(guid) ~= "string" then
        return false
    end
    local now = GetTime()
    local known = memo[guid]
    if known and now >= known.at and now - known.at <= MEMO_TIME then
        return known.replaced
    end
    pruneMemo(now)
    local replaced = false
    memo[guid] = { at = now, replaced = false }
    if (cfg.text == true or cfg.sound == true) and situationAllowed(cfg)
        and (cfg.targets ~= "players" or KS.IsPlayerGUID(guid)) then
        local steps = KS.Steps(cfg.steps)
        local count, tier = KS.Step(state, now, KS.Window(cfg.window), steps)
        if tier >= 1 then
            local shown = cfg.text == true and showText(cfg, tier, guid, false)
            local played = cfg.sound == true and KS.Sounds.Play(cfg, tier, false)
            replaced = cfg.replaceKill == true and (shown or played) == true
            memo[guid].replaced = replaced
        end
    end
    return replaced
end

local function onEvent(event)
    if type(event) == "table" and event.kind == "kill" then
        process(event.guid)
    end
end

-- True when this kill reaches a step whose text or sound is shown and the setting "Serie ersetzt Kill" is on. Processes the
-- kill if this module has not seen it yet.
function KS.ReplacesKill(guid)
    if not KS.running then
        return false
    end
    return process(guid) == true
end

local function resetState()
    state = { count = 0, last = nil }
    memo = {}
    previewRun = previewRun + 1
    KS.Sounds.Reset()
end

-- Starts or stops the engine, the events and the layout item to match the module.
function KS.Sync()
    local want = KS.running
    if want and not started then
        started = true
        resetState()
        ns.CombatText.Acquire(OWNER)
        ns.CombatEvents.Subscribe(OWNER, onEvent)
        ensureHolder()
    elseif not want and started then
        started = false
        ns.CombatEvents.Unsubscribe(OWNER)
        ns.CombatText.Release(OWNER)
        resetState()
    end
    ns.Owns.Changed()
end

-- The preview: the text of every step one after the other at the fixed place, with the sound when it is on. Not in combat.
function KS.Preview()
    local cfg = KS.Cfg()
    if InCombatLockdown() or type(cfg) ~= "table" then
        return false
    end
    previewRun = previewRun + 1
    local run = previewRun
    ns.CombatText.Clear()
    local count = #KS.Steps(cfg.steps)
    local gap = math.max(1.2, clamp(cfg.duration, 0.4, 3, 1.6) + 0.2)
    local function step(tier)
        local now = KS.Cfg()
        if run ~= previewRun or InCombatLockdown() or type(now) ~= "table" then
            return
        end
        if now.text == true then
            showText(now, tier, nil, true)
        end
        if now.sound == true then
            KS.Sounds.Play(now, tier, true)
        end
    end
    step(1)
    for tier = 2, count do
        C_Timer.After((tier - 1) * gap, function() step(tier) end)
    end
    return true
end

-- The test button of the sound: plays the current choice (the first step for the announcer).
function KS.TestSound()
    local cfg = KS.Cfg()
    if type(cfg) ~= "table" then
        return false
    end
    return KS.Sounds.Play(cfg, 1, true)
end

function M:OnEnable()
    KS.running = true
    local ok, err = pcall(KS.Sync)
    if not ok then
        fail("sync", err)
    end
end

function M:OnDisable()
    KS.running = false
    local ok, err = pcall(KS.Sync)
    if not ok then
        fail("sync.off", err)
    end
end

-- path nil: the profile changed, the streak starts anew. The other settings are read at each kill.
function M:OnSettings(path)
    if path == nil then
        resetState()
    end
    ns.Owns.Changed()
end

ns.Owns.Register("killStreak", function()
    return KS.running == true
end)
