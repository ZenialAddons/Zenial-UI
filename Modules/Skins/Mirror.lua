local ADDON, ns = ...

local C, E, D = ns.C, ns.E, ns.D
local Kit, SK = ns.Kit, ns.Skins

local type, ipairs, pairs = type, ipairs, pairs

-- Area "mirror": the mirror timers (breath, exhaustion, feign death; Blizzard_MirrorTimer/Mainline/MirrorTimer.lua and
-- .xml). The three timer frames sit in MirrorTimerContainer, an Edit Mode system laid out by the client. The client
-- fills and moves the bars itself; the area only changes how a bar looks: the ZenialUI bar texture and a colour per
-- timer, the design font on the text, the client's frame art transparent and a panel behind the bar. The client gives
-- the bar its atlas again in every Setup, so Setup is the post-hook.
local AREA = "mirror"

-- MirrorTimerAtlas (MirrorTimer.lua): the names of the timers
local COLORS = { BREATH = "info", EXHAUSTION = "warning", FEIGNDEATH = "accent", DEATH = "danger" }
local ART = { "Border", "TextBorder" }
local BACKGROUND_ATLAS = "ui-castingbar-background" -- the one texture of the timer without a key

local state = { hooked = setmetatable({}, { __mode = "k" }), frames = setmetatable({}, { __mode = "k" }) }

local function timers()
    local container = _G.MirrorTimerContainer
    return type(container) == "table" and type(container.mirrorTimers) == "table" and container.mirrorTimers or {}
end

local function hideBackground(frame, rec)
    if type(frame.GetRegions) ~= "function" then
        return
    end
    for _, region in ipairs({ frame:GetRegions() }) do
        if type(region) == "table" and type(region.GetAtlas) == "function" and region:GetAtlas() == BACKGROUND_ATLAS then
            Kit.HideArt(region)
            rec.background = rec.background or {}
            rec.background[region] = true
        end
    end
end

local function style(frame, timer)
    local bar = frame.StatusBar
    if type(bar) ~= "table" then
        return
    end
    local rec = state.frames[frame]
    if not rec then
        if C.inCombat() then
            return E.AfterCombat("zui_skins_mirror", SK.MirrorLater)
        end
        rec = {}
        rec.host = Kit.Host(frame, { relative = bar, pad = Kit.Px(frame, 1), surface = "bg", level = bar:GetFrameLevel() - frame:GetFrameLevel() - 1 })
        state.frames[frame] = rec
    end
    rec.host:Show()
    for _, key in ipairs(ART) do
        Kit.HideArt(frame[key])
    end
    hideBackground(frame, rec)
    bar:SetStatusBarTexture(D.tex[ns.Theme.barTexture] or D.tex.BarSoft)
    bar:SetStatusBarColor(D.color(COLORS[timer or frame.timer] or "accent"))
    if type(frame.Text) == "table" then
        Kit.SetFont(frame.Text, "strong")
    end
end

local function styleAll()
    for _, frame in ipairs(timers()) do
        if type(frame) == "table" and frame.timer then
            style(frame, frame.timer)
        end
    end
end

function SK.MirrorApply()
    SK.Run(AREA, styleAll)
end

-- The deferred form: nothing when the area was switched off while it waited.
function SK.MirrorLater()
    if SK.Switch(AREA) then
        SK.MirrorApply()
    end
end

local function install()
    local list = timers()
    if #list == 0 then
        error(ns.L("Dem Client fehlen die Spiegel-Timer.", "The client lacks the mirror timers."))
    end
    for _, frame in ipairs(list) do
        if type(frame) == "table" and SK.Once(state.hooked, frame) then
            SK.Hook(AREA, frame, "Setup", style)
        end
    end
end

local function restore()
    for frame, rec in pairs(state.frames) do
        rec.host:Hide()
        for _, key in ipairs(ART) do
            Kit.RestoreArt(frame[key])
        end
        for region in pairs(rec.background or {}) do
            Kit.RestoreArt(region)
        end
        Kit.RestoreFont(frame.Text)
    end
end

SK.Register(AREA, {
    Install = install,
    Apply = function()
        E.AfterCombat("zui_skins_mirror", SK.MirrorLater)
    end,
    Restore = restore,
})
