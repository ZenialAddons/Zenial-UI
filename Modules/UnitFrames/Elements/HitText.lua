local ADDON, ns = ...

local C, D, UF, Anim = ns.C, ns.D, ns.UF, ns.Anim

local GetTime, AbbreviateNumbers, type = GetTime, AbbreviateNumbers, type

-- Hit numbers on the portrait, like Blizzard's old hit indicator (CombatFeedback): the last hit, heal, miss or
-- immunity of the unit from UNIT_COMBAT fades in, holds and fades out. Without a portrait the numbers stand in the
-- middle of the health bar. The amount is secret in combat (API_CAPABILITIES A1): it only goes to AbbreviateNumbers
-- and the font string. A zero (a hit that was fully absorbed, blocked or resisted) is masked by the alpha of the text,
-- which the client takes from the secret amount; nothing compares it. Action and flags count only when plain.
-- Unverified in game; guard "uf.hittext" hides the text when it fails.

local KEY = "uf.hittext"
local FADE_IN, HOLD, FADE_OUT = 0.2, 0.7, 0.3
local PHYSICAL = Enum and Enum.Damageclass and Enum.Damageclass.MaskPhysical or 1

-- Actions shown as a word (the client's own localised global of the same name) and the size of the word.
local WORDS = { MISS = 1, DODGE = 1, PARRY = 1, EVADE = 1, DEFLECT = 1, REFLECT = 1, RESIST = 1, ABSORB = 1,
    BLOCK = 0.75, IMMUNE = 0.5 }
-- A hit of zero names why it did no damage.
local ZERO = { ABSORB = "ABSORB", BLOCK = "BLOCK", RESIST = "RESIST" }

-- Fade in, hold, fade out: one animation group per frame (no OnUpdate on unit frames); without animations (animation
-- level 0) the text is simply there. A timer hides it at the end either way; a newer hit moves that end.
local TOTAL = FADE_IN + HOLD + FADE_OUT

local function makeFade(box)
    local group = box:CreateAnimationGroup()
    local steps = { { 0, 1, FADE_IN }, { 1, 1, HOLD }, { 1, 0, FADE_OUT } }
    for i = 1, #steps do
        local a = group:CreateAnimation("Alpha")
        a:SetOrder(i)
        a:SetFromAlpha(steps[i][1])
        a:SetToAlpha(steps[i][2])
        a:SetDuration(steps[i][3])
    end
    group:SetToFinalAlpha(true)
    box.zuiFade = group
    box.zuiExpire = function()
        if GetTime() >= box.zuiEnd - 0.01 then
            box.zuiFade:Stop()
            box:Hide()
        end
    end
end

local function start(box, scale)
    box:SetScale(scale)
    box.zuiEnd = GetTime() + TOTAL
    box:Show()
    box.zuiFade:Stop()
    if Anim.level >= 1 then
        box:SetAlpha(0)
        box.zuiFade:Play()
    else
        box:SetAlpha(1)
    end
    C_Timer.After(TOTAL, box.zuiExpire)
end

local function showWord(frame, word, scale)
    local text = _G[word]
    if type(text) ~= "string" then
        return true
    end
    local fs = frame.zuiHitText
    fs:SetText(text)
    fs:SetAlpha(1)
    fs:SetTextColor(D.color("text"))
    start(frame.zuiHit, scale)
    return true
end

-- WOUND and HEAL carry an amount; the other actions are words. Returns true when handled (also when nothing is shown).
local function show(frame, action, flags, amount, school)
    action, flags = C.plain(action), C.plain(flags)
    if action ~= "WOUND" and action ~= "HEAL" then
        local size = WORDS[action]
        if size then
            return showWord(frame, action, size)
        end
        return true
    end
    if action == "HEAL" and not frame.zuiHitHeals then
        return true
    end
    local hidden = C.secret(amount)
    if not hidden and type(amount) ~= "number" then
        return true
    end
    if not hidden and amount == 0 then
        if action == "HEAL" then
            return true
        end
        return showWord(frame, ZERO[flags] or "MISS", 0.75)
    end
    local scale = 1
    if flags == "CRITICAL" or flags == "CRUSHING" then
        scale = 1.5
    elseif flags == "GLANCING" then
        scale = 0.75
    end
    local fs = frame.zuiHitText
    if action == "HEAL" then
        fs:SetTextColor(D.color("success"))
    else
        school = C.plain(school)
        if type(school) == "number" and school ~= PHYSICAL then
            fs:SetTextColor(D.color("warning"))
        else
            fs:SetTextColor(D.color("text"))
        end
    end
    fs:SetText(AbbreviateNumbers(amount))
    -- a secret amount sets the alpha itself: zero hides the text, any hit shows it
    if hidden then
        fs:SetAlpha(amount)
    else
        fs:SetAlpha(1)
    end
    start(frame.zuiHit, scale)
    return true
end

local function onCombat(frame, _, _, action, flags, amount, school)
    if C.guard(KEY, show, frame, action, flags, amount, school) ~= true then
        frame.zuiHit:Hide()
    end
end

local function wanted(frame, cfg)
    local hit = cfg.hitText
    return type(hit) == "table" and hit.enabled == true and not UF.IsEventless(frame.unit)
end

UF.Element("hittext", {
    events = { "UNIT_COMBAT" },
    on = { UNIT_COMBAT = onCombat },

    -- a full update after a unit switch drops the number of the last unit, and the still number of the preview
    Update = function(frame)
        local gen, box = frame.zuiSwitchGen or 0, frame.zuiHit
        if frame.zuiHitGen ~= gen or box.zuiEnd == math.huge then
            frame.zuiHitGen = gen
            box:Hide()
        end
    end,

    Enabled = wanted,

    Create = function(frame)
        local box = CreateFrame("Frame", nil, UF.TextLayer(frame))
        box:SetSize(1, 1)
        box:Hide()
        makeFade(box)
        local fs = D.text(box, "number", 20, "theme")
        fs:SetPoint("CENTER", box, "CENTER", 0, 0)
        fs:SetWordWrap(false)
        frame.zuiHit, frame.zuiHitText = box, fs
    end,

    Style = function(frame, cfg)
        local hit = cfg.hitText
        if type(hit) ~= "table" then
            frame.zuiHit:Hide()
            return
        end
        frame.zuiHitHeals = hit.heals == true
        D.font(frame.zuiHitText, "number", type(hit.size) == "number" and hit.size or 20, "theme")
        if not wanted(frame, cfg) then
            frame.zuiHit:Hide()
        end
    end,

    -- on the portrait while the frame has one, else in the middle of the health bar
    Layout = function(frame)
        local box = frame.zuiHit
        local anchor = frame.zuiHealth
        if frame.zuiPortrait and UF.PortraitStyle(frame) ~= "none" then
            anchor = frame.zuiPortrait
        end
        box:ClearAllPoints()
        box:SetPoint("CENTER", anchor, "CENTER", 0, 0)
    end,

    -- the settings preview shows a still number, so size and place can be judged
    Preview = function(frame)
        local box, fs = frame.zuiHit, frame.zuiHitText
        fs:SetText("248")
        fs:SetAlpha(1)
        fs:SetTextColor(D.color("text"))
        box:SetScale(1)
        box.zuiFade:Stop()
        box:SetAlpha(1)
        box.zuiEnd = math.huge
        box:Show()
    end,
})
