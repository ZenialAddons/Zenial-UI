local ADDON, ns = ...

-- The proc cards on the nameplates: the view (pool, placement, animation, life time), the plate resolution through ZENIAL UI's
-- anchor logic and the wiring of the module to the detection (Events.lua) and the log colours (LogColors.lua).
-- The look of one card is in Card.lua. The view knows nothing of the game but through its api, so it runs in the tests:
--   api.root() -> frame            parent of the cards and anchor of a card without a plate
--   api.animation(anim, age, duration, intensity) -> scale, alpha, dx, dy   (the curve follows the animation level itself)
--   api.level() -> number (optional, default 2)  the animation level: at 0 a card ends without its fade-out
--   api.resolve(ref) -> anchor, valid   anchor frame of the plate (nil while the plate is in transition); valid = false when
--                                       the plate is gone or belongs to another unit now
--   api.env                        see Card.lua
local PF = ns.ProcFx or {}
ns.ProcFx = PF
PF.Cards = PF.Cards or {}
local Cards = {}
PF.Cards.Manager = Cards
local Card = PF.Cards.Card

local MAX_ACTIVE, MAX_PER_TARGET = 40, 4
local REVALIDATE_INTERVAL = .1
local SCREEN = {} -- the stack key of the cards that stand on the screen (preview)

local function finite(value)
    return type(value) == "number" and value == value and value < math.huge and value > -math.huge
end

local function sameTarget(a, b)
    return a and b and a.plate == b.plate and a.unit == b.unit and a.guid == b.guid
end

local function detach(card)
    card.frame:Hide()
    card.frame:ClearAllPoints()
    card.attached, card.placedX, card.placedY = nil, nil, nil
end

-- How long a card fades out at the end of its life: a quarter of its duration (1.4 s gives 0.35 s). The saved "fade" and
-- "scale" are not read; a card is always drawn at scale 1.
function Cards.FadeTime(duration)
    return duration * 0.25
end

function Cards.NewView(api)
    local view = {}
    local active, pool, offsets = {}, {}, {}
    local function level()
        local value = api.level and api.level()
        return type(value) == "number" and value or 2
    end
    local lastNow, nextValidation = 0, 0

    local function release(index)
        local card = table.remove(active, index)
        detach(card)
        Card.Clear(card)
        card.target, card.anchor = nil, nil
        pool[#pool + 1] = card
    end

    local function position(card, anchor, previousBottom, now)
        local age = math.max(0, now - card.started)
        local factor, alpha, dx, dy = api.animation(card.anim, age, card.duration, 1)
        local scale = card.scale * factor
        local opacity = card.anim == "fade" and age < card.duration * .15 and alpha or 1
        local remaining = card.duration - age
        if card.fade > 0 and remaining < card.fade and level() >= 1 then
            opacity = opacity * math.max(0, remaining / card.fade)
        end
        if card.opacity ~= opacity then
            card.frame:SetAlpha(opacity)
            card.opacity = opacity
        end
        if card.drawScale ~= scale then
            card.frame:SetScale(scale)
            card.drawScale = scale
        end
        local centerY, halfHeight = card.y + dy, card.height * scale / 2
        if previousBottom then centerY = math.min(centerY, previousBottom - 4 - halfHeight) end
        local x = (card.x + dx) / scale
        local y = centerY / scale
        if card.attached ~= anchor or card.placedX ~= x or card.placedY ~= y then
            card.frame:ClearAllPoints()
            local ok
            if card.target then
                ok = pcall(card.frame.SetPoint, card.frame, "LEFT", anchor, "RIGHT", x, y)
            else
                ok = pcall(card.frame.SetPoint, card.frame, "CENTER", anchor, "CENTER", x, y)
            end
            if not ok then return end
            if not card.attached then card.frame:Show() end
            card.attached, card.placedX, card.placedY = anchor, x, y
        end
        return centerY - halfHeight
    end

    local function arrange(now)
        local index = 1
        while index <= #active do
            local card = active[index]
            if not card.anchor then
                if card.attached then detach(card) end
                index = index + 1
            else
                local key = card.target and card.target.plate or SCREEN
                local bottom = position(card, card.anchor, offsets[key], now)
                if bottom then
                    offsets[key] = bottom
                    index = index + 1
                else
                    release(index)
                end
            end
        end
        for key in pairs(offsets) do offsets[key] = nil end
    end

    local function expire(now)
        for index = #active, 1, -1 do
            local card = active[index]
            if now - card.started >= card.duration then release(index) end
        end
    end

    local function start(proc, model, target, anchor, cfg, now)
        expire(now)
        local count, replace = 0, nil
        for index, card in ipairs(active) do
            if sameTarget(card.target, target) or (not target and not card.target) then
                count = count + 1
                if not replace and (card.complete or not target) then replace = index end
            end
        end
        local over = count >= (target and MAX_PER_TARGET or 2)
        if replace and (over or #active >= MAX_ACTIVE) then
            release(replace)
        elseif over then
            return false
        elseif #active >= MAX_ACTIVE then
            release(1) -- the total cap: the oldest card gives way to the new one
        end
        local card = table.remove(pool) or Card.Create(api.env, api.root())
        if not card then return false end
        card.frame:SetFrameStrata(target and "HIGH" or "TOOLTIP")
        card.frame:SetClampedToScreen(not target)
        Card.Fill(card, model, cfg)
        card.target, card.anchor, card.complete = target, anchor, proc.complete == true
        card.started, card.duration = now, cfg.duration
        card.anim, card.fade, card.scale = cfg.anim, Cards.FadeTime(card.duration), 1
        card.x, card.y = target and cfg.x or 0, target and cfg.y or 0
        if #active == 0 then nextValidation = now + REVALIDATE_INTERVAL end
        active[#active + 1] = card
        lastNow = now
        arrange(now)
        return active[#active] == card
    end

    -- A finished proc. proc.target = {unit, guid}; ref (optional) is the resolved plate {unit, guid, plate}: without a plate
    -- there is no card. amountsOn: the amounts may be shown.
    function view:Present(proc, ref, cfg, now, amountsOn)
        if cfg.enabled ~= true or not finite(now) or type(proc) ~= "table" or not ref then return false end
        local src = cfg.sources
        if type(src) == "table" and src[proc.source] ~= true then return false end
        local anchor, valid = api.resolve(ref)
        if not valid then return false end
        local model = Card.Content(api.env, proc, cfg, amountsOn)
        if not model then return false end
        return start(proc, model, { unit = ref.unit, guid = ref.guid, plate = ref.plate }, anchor, cfg, now)
    end

    -- A sample card (plain figures) at a plate (ref) or in the middle of the screen.
    function view:Sample(proc, ref, cfg, now)
        if not finite(now) or not api.root() then return false end
        local target, anchor
        if ref then
            local a, valid = api.resolve(ref)
            if valid then
                target, anchor = { unit = ref.unit, guid = ref.guid, plate = ref.plate }, a
            end
        end
        local model = Card.Content(api.env, proc, cfg, true)
        if not model then return false end
        return start(proc, model, target, target and anchor or api.root(), cfg, now)
    end

    local function validate(unit)
        for index = #active, 1, -1 do
            local card = active[index]
            local target = card.target
            if target and (not unit or target.unit == unit) then
                local anchor, valid = api.resolve(target)
                if valid then card.anchor = anchor else release(index) end
            end
        end
    end

    -- The plate of a unit was removed or its answer changed.
    function view:Invalidate(unit)
        if #active == 0 then return end
        validate(unit)
        arrange(lastNow)
    end

    function view:Update(now)
        if #active == 0 or not finite(now) then return end
        lastNow = now
        expire(now)
        if now >= nextValidation then
            validate()
            nextValidation = now + REVALIDATE_INTERVAL
        end
        arrange(now)
    end

    function view:Reset()
        for index = #active, 1, -1 do release(index) end
    end

    function view:Count() return #active end
    function view:Busy() return #active > 0 end
    return view
end

-- The game -------------------------------------------------------------------------------------------------------------------

local KEY = "modules.procfx.cards"
local state = { moduleOn = false, running = false }
Cards.state = state

local function plain(value)
    return ns.C.plain(value)
end

local function cfg()
    local value = ns.DB.Get(KEY)
    return type(value) == "table" and value or {}
end
Cards.Cfg = cfg

local function spellName(id)
    local api = _G.C_Spell
    if type(api) ~= "table" or type(api.GetSpellName) ~= "function" then return nil end
    local ok, value = pcall(api.GetSpellName, id)
    value = ok and plain(value) or nil
    if type(value) == "string" and value ~= "" then return value end
end

local function spellIcon(id)
    local api = _G.C_Spell
    if type(api) ~= "table" or type(api.GetSpellTexture) ~= "function" then return nil end
    local ok, value = pcall(api.GetSpellTexture, id)
    value = ok and plain(value) or nil
    if type(value) == "number" or type(value) == "string" then return value end
end

local NO_NOTO = { koKR = true, zhCN = true, zhTW = true }

local function realEnv()
    local D, Pixel = ns.D, ns.Pixel
    local env = { CreateFrame = _G.CreateFrame, tr = ns.L, spellName = spellName, spellIcon = spellIcon }
    function env.font()
        if NO_NOTO[_G.GetLocale()] then return _G.STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF" end
        return D.fonts.strong or D.fonts.body or _G.STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
    end
    function env.color(key) return D.color(key) end
    function env.edge() return Pixel and Pixel.px(1) or 1 end
    local LA = PF.LineAmount
    env.renderer = LA and LA.Shared and LA.Shared() or nil
    return env
end

-- The environment of a card in the settings preview: the real one without the line renderer (the figures are plain text).
function Cards.PreviewEnv()
    local env = realEnv()
    env.renderer = nil
    return env
end

-- The unit token of the plate a ref {unit, guid} stands for; nil when it has none.
local function plateToken(unit, guid)
    if type(unit) == "string" and unit:find("^nameplate%d+$") then return unit end
    if type(unit) ~= "string" or type(_G.UnitExists) ~= "function" then return nil end
    for i = 1, 40 do
        local token = "nameplate" .. i
        if _G.UnitExists(token) then
            if guid ~= nil then
                if plain(_G.UnitGUID(token)) == guid then return token end
            elseif plain(_G.UnitIsUnit(token, unit)) == true then
                return token
            end
        end
    end
end

local function nativePlate(token)
    local plates = _G.C_NamePlate
    if type(plates) ~= "table" or type(plates.GetNamePlateForUnit) ~= "function" then return nil end
    local ok, plate = pcall(plates.GetNamePlateForUnit, token)
    if ok and type(plate) == "table" then return plate end
end

-- {unit, guid, plate} for a target {unit, guid} of a proc, or nil without a plate.
function Cards.Ref(target)
    if type(target) ~= "table" then return nil end
    local guid = plain(target.guid)
    if type(guid) ~= "string" or guid == "" then guid = nil end
    local token = plateToken(target.unit, guid)
    if not token then return nil end
    local plate = nativePlate(token)
    if not plate then return nil end
    if guid == nil then
        local own = plain(_G.UnitGUID(token))
        if type(own) == "string" and own ~= "" then guid = own end
    end
    return { unit = token, guid = guid, plate = plate }
end

-- The anchor frame for a ref through ZENIAL UI's anchor provider (its own plates and the native ones). Returns anchor, valid:
-- valid = false when the plate is gone or the token belongs to another unit now; anchor = nil while the plate is in transition.
function Cards.Resolve(ref)
    if nativePlate(ref.unit) ~= ref.plate then return nil, false end
    if ref.guid ~= nil and plain(_G.UnitGUID(ref.unit)) ~= ref.guid then return nil, false end
    local provider = _G.ZenialUI and _G.ZenialUI.NameplateAnchor
    if type(provider) ~= "table" or type(provider.Get) ~= "function" then return ref.plate, true end
    local ok, status, anchor, generation = pcall(provider.Get, ref.unit, ref.plate)
    if ok and type(status) == "string" then
        if status == "native" then return ref.plate, true end
        if status == "zenial" and anchor and type(generation) == "number" and generation > 0 then return anchor, true end
    end
    return nil, true -- pending or a provider that fails: wait, never anchor to the hidden native visuals
end

local view, ticker
local ticking -- the timer of animation level 0 runs
local TICK_KEY, STATIC_TICK = "ZUI_procCards", 0.05

local function now()
    local ok, t = pcall(_G.GetTime)
    t = ok and plain(t) or nil
    if finite(t) then return t end
end

local function animLevel()
    local CT = ns.CombatText
    return CT and CT.Level and CT.Level() or 2
end

local function stopTicker()
    if ticker then ticker:SetScript("OnUpdate", nil) end
    if ticking then
        ticking = false
        ns.E.Cancel(TICK_KEY)
    end
end

local function tick()
    local t = now()
    if t then view:Update(t) end
    if not view:Busy() then stopTicker() end
end

-- At animation level 0 the cards stand still: a timer looks for their end and their plates; else an OnUpdate draws them.
local function startTicker()
    if animLevel() < 1 then
        if ticker then ticker:SetScript("OnUpdate", nil) end
        if not ticking then
            ticking = true
            ns.E.Every(TICK_KEY, STATIC_TICK, tick)
        end
        return
    end
    if ticking then
        ticking = false
        ns.E.Cancel(TICK_KEY)
    end
    ticker = ticker or _G.CreateFrame("Frame")
    ticker:SetScript("OnUpdate", tick)
end

-- A level change: running cards switch the driver and settle at their next update.
if ns.E and ns.E.On then
    ns.E.On("ZUI_PERF_CHANGED", function()
        if view and view:Busy() then startTicker() end
    end, "procfx.cards")
end

local function theView()
    if not view then
        view = Cards.NewView({
            root = function() return ns.Root end,
            animation = function(...) return ns.CombatText.Animation(...) end,
            level = animLevel,
            resolve = Cards.Resolve,
            env = realEnv(),
        })
    end
    return view
end

function Cards.View() return theView() end

-- Amounts may be shown: the switch is on and the log colours are active.
local function amountsOn(c)
    local LC = PF.LogColors
    return c.amounts == true and LC ~= nil and LC.Active() == true
end

-- A finished proc of the detection.
function Cards.OnProc(proc)
    if not state.running then return end
    local c = cfg()
    local t = now()
    if not t then return end
    local v = theView()
    local ref = Cards.Ref(proc.target)
    if v:Present(proc, ref, c, t, amountsOn(c)) then startTicker() end
end

-- Preview: a card with two amounts and one with an amount and a miss, at the target's plate or in the middle of the screen. Out
-- of combat only; the figures are plain text (a combat log line cannot be made up).
function Cards.Preview()
    if ns.C.inCombat() then return false end
    local c = cfg()
    local t = now()
    if not t then return false end
    local v = theView()
    local ref = Cards.Ref({ unit = "target" })
    local id = 439440
    local base = { source = "cooldown", spellID = id, name = spellName(id), icon = spellIcon(id), complete = true }
    local two, withMiss = {}, {}
    for k, v2 in pairs(base) do two[k], withMiss[k] = v2, v2 end
    two.lines = { { text = "291" }, { text = "317" } }
    withMiss.lines = { { text = "412" }, { miss = true } }
    local shown = v:Sample(two, ref, c, t)
    shown = v:Sample(withMiss, ref, c, t) or shown
    if shown then startTicker() end
    return shown
end

function Cards.Reset()
    if view then view:Reset() end
    stopTicker()
end

local function detectConfig(c)
    local s = type(c.sources) == "table" and c.sources or {}
    return { extra = s.extra == true, cooldown = s.cooldown == true, spell = s.spell == true }
end

local plateEvents = false
local function onPlateRemoved(_, unit)
    if view and type(unit) == "string" then view:Invalidate(unit) end
end

-- Brings the detection, the log colours and the answer to ZENIAL Crit in line with the settings and the module.
function Cards.Sync()
    local c = cfg()
    local src = type(c.sources) == "table" and c.sources or {}
    local on = state.moduleOn and c.enabled == true and (src.extra == true or src.cooldown == true or src.spell == true)
    local Ev, LC = PF.Cards.Events, PF.LogColors
    local was = state.running
    state.running = on
    if on then
        if not plateEvents then
            plateEvents = true
            ns.E.On("NAME_PLATE_UNIT_REMOVED", onPlateRemoved, "procfx")
        end
        Ev.Start(detectConfig(c), Cards.OnProc)
    else
        if plateEvents then
            plateEvents = false
            ns.E.Off("NAME_PLATE_UNIT_REMOVED", onPlateRemoved)
        end
        Ev.Stop()
        Cards.Reset()
    end
    if LC then LC.SetWanted(on and c.amounts == true) end
    if on then
        Ev.SyncLines()
        -- the registry marks the module active only after its start: ask the log colours again then
        ns.E.NextFrame("zui_procfx_cards_sync", function()
            if state.running then
                if LC then LC.Sync() end
                Ev.SyncLines()
            end
        end)
    end
    if was ~= on then ns.Owns.Changed() end
end

function Cards.Enable()
    state.moduleOn = true
    Cards.Sync()
end

function Cards.Disable()
    state.moduleOn = false
    Cards.Sync()
end

-- The cards are shown by ZENIAL UI: the module runs and the switch is on.
-- The spell source needs classified combat log lines: the amounts are on and the palette is live.
function Cards.LinesReady()
    local LC = PF.LogColors
    if not (LC and Cards.AmountsOn()) then return false end
    local ok, status = pcall(LC.Status, Card.AmountPx(cfg().size or 13))
    return ok and status == "ok"
end

-- The cards are shown by ZENIAL UI: the module runs and one source is on that works. "Spell" counts only with lines.
ns.Owns.Register("procCards", function()
    if state.running ~= true then return false end
    local src = cfg().sources
    src = type(src) == "table" and src or {}
    return src.extra == true or src.cooldown == true or (src.spell == true and Cards.LinesReady())
end)

-- The status line of the amounts on the cards page: "" when there is nothing to say.
function Cards.AmountStatus()
    local c = cfg()
    local LC = PF.LogColors
    if not (c.enabled == true and c.amounts == true and LC and LC.Consent()) then return "" end
    local status = LC.Status(Card.AmountPx(c.size or 13))
    local L = ns.L
    local texts = {
        reload = L("Aktiv nach /reload.", "Active after /reload."),
        filter = L("Im Kampflog „Meine Aktionen“ wählen.", "Select “My actions” in the combat log."),
        timestamps = L("Zeitstempel im Kampflog ausschalten.", "Turn off timestamps in the combat log."),
        foreign = L("HIVE Combat verwaltet den Kampflog.", "HIVE Combat manages the combat log."),
        noaddon = L("Der Kampflog ist nicht geladen.", "The combat log is not loaded."),
        locale = L("In dieser Spielsprache nicht verfügbar.", "Not available in this game language."),
    }
    return texts[status] or ""
end

-- The switch of the amounts: on means the setting and the consent (account-wide). Switching on asks for the consent.
function Cards.AmountsOn()
    local LC = PF.LogColors
    return cfg().amounts == true and LC ~= nil and LC.Consent() == true
end

function Cards.SetAmounts(value)
    local LC = PF.LogColors
    value = value == true
    if value and LC then LC.SetConsent(true) end
    ns.DB.Set(KEY .. ".amounts", value)
    Cards.Sync() -- the setting may not have changed (default on, consent was missing)
end
