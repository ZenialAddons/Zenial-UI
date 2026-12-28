local ADDON, ns = ...

local C, D, Pixel = ns.C, ns.D, ns.Pixel
local Cast = ns.Cast
local px = Pixel.px
local issecret = C.secret
local GetTime = GetTime
local ALPHA_ON, ALPHA_OFF = C.ALPHA_ON, C.ALPHA_OFF

-- Extras of the cast bar, every one a switch that is off by default (cfg.showRank, cfg.showLatency, cfg.showTicks,
-- cfg.targetsYou). A bar with all of them off gets no extra event, no extra frame and no call from here:
--   * rank:      the rank text of the spell (C_Spell.GetSpellSubtext) behind the name; only shown, never compared
--   * latency:   a strip at the end of the bar (the start of a channel): the time between UNIT_SPELLCAST_SENT and the start of the
--                cast, or the network latency when that time is not plausible. Player only (the times are plain there)
--   * ticks:     marks at every tick of a channel the DoT data (DotForecast/SpellData.lua) knows. Player only
--   * targetsYou: a frame around the bar, shown through SetAlphaFromBoolean(PlayerIsSpellTarget(unit)); the answer may be secret
-- Everything the client may refuse runs through ns.C.guard; what is not known is not drawn.
local X = {}
Cast.Extras = X

local MAX_TICKS = 20
local MARGIN = 0.25 -- seconds a measured time may exceed the network latency and still count as plausible

local function api(name)
    local fn = _G[name]
    if type(fn) == "function" then
        return fn
    end
end

-- True when the settings of the bar ask for anything from here.
function X.Wants(cfg)
    return cfg ~= nil and (cfg.showRank == true or cfg.showLatency == true or cfg.showTicks == true or cfg.targetsYou == true)
end

-- The events of a bar beyond the ones every bar has (UNIT_SPELLCAST_SENT: player latency; UNIT_TARGET: "targets you").
function X.ExtraEvents(bar)
    local cfg = bar.zuiCfg
    if not cfg then
        return nil
    end
    local sent = cfg.showLatency == true and bar.unit == "player"
    local target = cfg.targetsYou == true
    if sent and target then
        return { "UNIT_SPELLCAST_SENT", "UNIT_TARGET" }
    elseif sent then
        return { "UNIT_SPELLCAST_SENT" }
    elseif target then
        return { "UNIT_TARGET" }
    end
end

-- The answer of the cast info of an own unit: label (Cast.Label), start and end (ms) and spell id; every value only when it is
-- plain.
local function ownInfo(unit, kind)
    local name, startMs, endMs, spellID
    if kind == "channel" then
        local fn = api("UnitChannelInfo")
        if fn then
            local n, t, _, s, e, _, _, id = fn(unit)
            name, startMs, endMs, spellID = Cast.Label(n, t), s, e, id
        end
    else
        local fn = api("UnitCastingInfo")
        if fn then
            local n, t, _, s, e, _, _, _, id = fn(unit)
            name, startMs, endMs, spellID = Cast.Label(n, t), s, e, id
        end
    end
    if issecret(name) or issecret(startMs) or issecret(endMs) or issecret(spellID) then
        return nil
    end
    return name, startMs, endMs, spellID
end

-- Rank ------------------------------------------------------------------------------------------------------------------------

local function applyRank(bar, kind)
    local unit = bar.unit
    if not bar.zuiCfg.showName or (unit ~= "player" and unit ~= "pet") then
        return true
    end
    local name, _, _, spellID = ownInfo(unit, kind)
    if type(name) ~= "string" or type(spellID) ~= "number" then
        return true
    end
    local subtext = C_Spell and C_Spell.GetSpellSubtext
    if type(subtext) ~= "function" then
        return true
    end
    local rank = subtext(spellID)
    if type(rank) == "string" and not issecret(rank) and rank ~= "" then
        bar.zuiName:SetFormattedText("%s %s", name, rank)
    end
    return true
end

-- Latency strip -----------------------------------------------------------------------------------------------------------------

-- The network latency in seconds (the larger of home and world), or nil.
local function netLatency()
    local fn = api("GetNetStats")
    if not fn then
        return nil
    end
    local _, _, home, world = fn()
    if issecret(home) or issecret(world) then
        return nil
    end
    local best
    if type(home) == "number" then
        best = home
    end
    if type(world) == "number" and (best == nil or world > best) then
        best = world
    end
    return best and best / 1000 or nil
end

function X.OnSent(bar)
    bar.zuiSent = GetTime()
end

-- The latency of the cast that starts now, in seconds, or nil. Consumes the time of the last SENT.
local function measureLatency(bar)
    local sent = bar.zuiSent
    bar.zuiSent = nil
    local measured
    if sent then
        measured = math.max(GetTime() - sent, 0)
    end
    local net = netLatency()
    if measured and (net == nil or measured < net + MARGIN) then
        return measured
    end
    return net
end

local function stripOf(bar)
    local strip = bar.zuiLatStrip
    if not strip then
        strip = bar.zuiOver:CreateTexture(nil, "ARTWORK")
        bar.zuiLatStrip = strip
    end
    return strip
end

local function hideStrip(bar)
    local strip = bar.zuiLatStrip
    if strip then
        strip:Hide()
    end
end

local function applyLatency(bar, kind, isNew)
    if bar.unit ~= "player" then
        return true
    end
    if isNew then
        bar.zuiLatency = measureLatency(bar)
    end
    local latency = bar.zuiLatency
    local _, startMs, endMs = ownInfo(bar.unit, kind)
    local sb = bar.zuiBar
    -- strip and marks sit on zuiOver; sb may be scaled by Art.fitScale, so the width is read in the units of zuiOver
    -- (SetAllPoints(sb)), not of sb
    local width = bar.zuiOver:GetWidth()
    if type(width) == "number" then
        width = width + (bar.zuiEndReach or 0) -- (a bar that ends on the slope of its end piece is that much wider than zuiOver)
    end
    if type(latency) ~= "number" or type(startMs) ~= "number" or type(endMs) ~= "number" or type(width) ~= "number"
        or width <= 0 or endMs <= startMs then
        hideStrip(bar)
        return true
    end
    local fraction = latency / ((endMs - startMs) / 1000)
    if fraction > 1 then
        fraction = 1
    end
    local w = math.max(fraction * width, px(1))
    local strip = stripOf(bar)
    local r, g, b = D.color("danger")
    strip:SetColorTexture(r, g, b, 0.55)
    strip:ClearAllPoints()
    if kind == "channel" then
        strip:SetPoint("TOPLEFT", sb, "TOPLEFT", 0, 0)
        strip:SetPoint("BOTTOMLEFT", sb, "BOTTOMLEFT", 0, 0)
    else
        strip:SetPoint("TOPRIGHT", sb, "TOPRIGHT", 0, 0)
        strip:SetPoint("BOTTOMRIGHT", sb, "BOTTOMRIGHT", 0, 0)
    end
    strip:SetWidth(w)
    if bar.zuiEndMask then
        bar.zuiEndMask:Put(strip)
    end
    strip:Show()
    return true
end

-- Channel ticks -----------------------------------------------------------------------------------------------------------------

local function hideTicks(bar)
    local list = bar.zuiTicks
    if list then
        for i = 1, #list do
            list[i]:Hide()
        end
    end
end

-- The number of ticks of a channel of the DoT data, or nil: a channel the data does not know (or a spell with ticks that depend on
-- combo points) gets no marks.
local function tickCount(spellID)
    local dots = ns.Dots
    local spells = dots and dots.Spells
    if type(spells) ~= "table" or type(spells.Info) ~= "function" then
        return nil
    end
    local info = spells.Info(spellID)
    if type(info) ~= "table" or info.channel ~= true or info.finisher or type(info.ticks) ~= "number" then
        return nil
    end
    if info.ticks < 2 or info.ticks > MAX_TICKS then
        return nil
    end
    return info.ticks
end

local function applyTicks(bar, kind)
    if kind ~= "channel" or bar.unit ~= "player" then
        hideTicks(bar)
        return true
    end
    local _, _, _, spellID = ownInfo(bar.unit, kind)
    local count = type(spellID) == "number" and tickCount(spellID) or nil
    local sb = bar.zuiBar
    -- strip and marks sit on zuiOver; sb may be scaled by Art.fitScale, so the width is read in the units of zuiOver
    -- (SetAllPoints(sb)), not of sb
    local width = bar.zuiOver:GetWidth()
    if type(width) == "number" then
        width = width + (bar.zuiEndReach or 0)
    end
    if not count or type(width) ~= "number" or width <= 0 then
        hideTicks(bar)
        return true
    end
    local list = bar.zuiTicks
    if not list then
        list = {}
        bar.zuiTicks = list
    end
    for i = 1, count - 1 do
        local tick = list[i]
        if not tick then
            tick = bar.zuiOver:CreateTexture(nil, "ARTWORK")
            list[i] = tick
        end
        tick:SetColorTexture(0, 0, 0, 0.55)
        tick:ClearAllPoints()
        local x = width * i / count
        tick:SetPoint("TOPLEFT", sb, "TOPLEFT", x, 0)
        tick:SetPoint("BOTTOMLEFT", sb, "BOTTOMLEFT", x, 0)
        tick:SetWidth(px(1))
        tick:Show()
    end
    for i = count, #list do
        list[i]:Hide()
    end
    return true
end

-- "Targets you" -----------------------------------------------------------------------------------------------------------------

local EDGES = { "TOP", "BOTTOM", "LEFT", "RIGHT" }

local function youFrame(bar)
    local frame = bar.zuiYou
    if frame then
        return frame
    end
    frame = CreateFrame("Frame", nil, bar)
    frame:SetFrameLevel(bar:GetFrameLevel() + 8)
    local t = px(2)
    frame:SetPoint("TOPLEFT", bar, "TOPLEFT", -t, t)
    frame:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", t, -t)
    local r, g, b = D.color("danger")
    for i = 1, #EDGES do
        local edge = frame:CreateTexture(nil, "OVERLAY")
        edge:SetColorTexture(r, g, b, 1)
        if EDGES[i] == "TOP" or EDGES[i] == "BOTTOM" then
            edge:SetPoint(EDGES[i] .. "LEFT", frame, EDGES[i] .. "LEFT", 0, 0)
            edge:SetPoint(EDGES[i] .. "RIGHT", frame, EDGES[i] .. "RIGHT", 0, 0)
            edge:SetHeight(t)
        else
            edge:SetPoint("TOP" .. EDGES[i], frame, "TOP" .. EDGES[i], 0, -t)
            edge:SetPoint("BOTTOM" .. EDGES[i], frame, "BOTTOM" .. EDGES[i], 0, t)
            edge:SetWidth(t)
        end
    end
    frame:SetAlpha(ALPHA_OFF)
    bar.zuiYou = frame
    return frame
end

local function applyYou(bar)
    local frame = youFrame(bar)
    local answer = api("PlayerIsSpellTarget")
    if not answer or not bar.unit then
        frame:SetAlpha(ALPHA_OFF)
        return true
    end
    -- the answer goes to the setter unread: it is a secret boolean for the casts of other units
    frame:SetAlphaFromBoolean(answer(bar.unit), ALPHA_ON, ALPHA_OFF)
    return true
end

-- The target of the caster changed: the answer is asked again while a cast runs.
function X.OnTarget(bar)
    local state = bar.zuiState
    if bar.zuiCfg and bar.zuiCfg.targetsYou == true and (state == "cast" or state == "channel") then
        if C.guard("cast.extras.you", applyYou, bar) == nil then
            local frame = bar.zuiYou
            if frame then
                frame:SetAlpha(ALPHA_OFF)
            end
        end
    end
end

-- Entry points of Cast.lua ----------------------------------------------------------------------------------------------------

-- A cast or channel is shown (also again after a delay: isNew is false then).
function X.Present(bar, kind, isNew)
    local cfg = bar.zuiCfg
    if cfg.showRank == true then
        C.guard("cast.extras.rank", applyRank, bar, kind)
    end
    if cfg.showLatency == true then
        C.guard("cast.extras.latency", applyLatency, bar, kind, isNew)
    elseif bar.zuiLatStrip then
        hideStrip(bar)
    end
    if cfg.showTicks == true then
        C.guard("cast.extras.ticks", applyTicks, bar, kind)
    elseif bar.zuiTicks then
        hideTicks(bar)
    end
    if cfg.targetsYou == true then
        X.OnTarget(bar)
    elseif bar.zuiYou then
        bar.zuiYou:SetAlpha(ALPHA_OFF)
    end
end

-- The cast ended (the bar may still fade out): the "targets you" frame goes.
function X.Ended(bar)
    local frame = bar.zuiYou
    if frame then
        frame:SetAlpha(ALPHA_OFF)
    end
end

-- Back to a clean bar.
function X.Clear(bar)
    X.Ended(bar)
    hideStrip(bar)
    hideTicks(bar)
    bar.zuiLatency, bar.zuiSent = nil, nil
end
