local ADDON, ns = ...

local E, Perf = ns.E, ns.Perf
local secret = ns.C.secret

-- Alpha and translation animations only. No helper shows, hides, anchors or resizes anything, so they work on
-- protected frames in combat. Level 0 sets end states directly and never creates an animation object;
-- level 1 animates fades only; level 2 and up animates everything.
local Anim = { level = Perf.k.animLevel }
ns.Anim = Anim

local PULSE_LOW = 0.45
local PULSE_SECONDS = 0.7

local states = setmetatable({}, { __mode = "k" })

local function stateOf(region)
    local st = states[region]
    if not st then
        st = {}
        states[region] = st
    end
    return st
end

local function stop(group)
    if group and group:IsPlaying() then
        group:Stop()
    end
end

-- `from`: the alpha the region has now, for a caller that knows it; without it the alpha is read. The client returns
-- a secret number for a region below a frame whose alpha came from a secret value (a party member that fades by
-- range); that can neither be compared nor animated from, so the end state is then set at once.
function Anim.fade(region, toAlpha, seconds, from)
    local st = states[region]
    if Anim.level < 1 or type(seconds) ~= "number" or seconds <= 0 then
        if st and st.fade then
            stop(st.fade.group)
        end
        region:SetAlpha(toAlpha)
        return
    end
    if from == nil then
        from = region:GetAlpha()
    end
    if secret(from) or from == toAlpha then
        if st and st.fade then
            stop(st.fade.group)
        end
        region:SetAlpha(toAlpha)
        return
    end
    st = st or stateOf(region)
    local f = st.fade
    if not f then
        local group = region:CreateAnimationGroup()
        f = { group = group, alpha = group:CreateAnimation("Alpha"), target = toAlpha }
        group:SetToFinalAlpha(true)
        group:SetScript("OnFinished", function()
            region:SetAlpha(f.target)
        end)
        st.fade = f
    end
    stop(f.group)
    f.target = toAlpha
    f.alpha:SetFromAlpha(from)
    f.alpha:SetToAlpha(toAlpha)
    f.alpha:SetDuration(seconds)
    f.group:Play()
end

-- A short rise to full alpha and back to where the region was.
function Anim.flash(region, seconds)
    if Anim.level < 2 or type(seconds) ~= "number" or seconds <= 0 then
        return
    end
    local base = region:GetAlpha()
    if base >= 1 then
        return
    end
    local st = stateOf(region)
    local f = st.flash
    if not f then
        local group = region:CreateAnimationGroup()
        f = { group = group, up = group:CreateAnimation("Alpha"), down = group:CreateAnimation("Alpha"), base = base }
        f.up:SetOrder(1)
        f.down:SetOrder(2)
        -- The flash never writes its alpha into the region: the client may stop the group without OnFinished (seen on
        -- the target frame shown on the first target), and a written alpha would stay where the stop left it.
        group:SetToFinalAlpha(false)
        group:SetScript("OnFinished", function()
            region:SetAlpha(f.base)
        end)
        st.flash = f
    end
    stop(f.group)
    f.base = base
    f.up:SetFromAlpha(base)
    f.up:SetToAlpha(1)
    f.up:SetDuration(seconds * 0.35)
    f.down:SetFromAlpha(1)
    f.down:SetToAlpha(base)
    f.down:SetDuration(seconds * 0.65)
    f.group:Play()
end

local function startPulse(region, st)
    local f = st.pulse
    if not f then
        local group = region:CreateAnimationGroup()
        f = { group = group, alpha = group:CreateAnimation("Alpha") }
        group:SetLooping("BOUNCE")
        f.alpha:SetFromAlpha(1)
        f.alpha:SetToAlpha(PULSE_LOW)
        f.alpha:SetDuration(PULSE_SECONDS)
        st.pulse = f
    end
    if not f.group:IsPlaying() then
        f.group:Play()
    end
end

-- A looping alpha pulse (for warnings). Below level 2 the region just stays at full alpha while on.
function Anim.pulse(region, on)
    local st = states[region]
    if on then
        st = st or stateOf(region)
        if not st.pulsing then
            st.pulsing = true
            st.pulseBase = region:GetAlpha()
        end
        if Anim.level >= 2 then
            startPulse(region, st)
        else
            region:SetAlpha(1)
        end
    elseif st and st.pulsing then
        st.pulsing = false
        if st.pulse then
            stop(st.pulse.group)
        end
        if Anim.level < 2 then
            region:SetAlpha(st.pulseBase)
        end
    end
end

-- The frame ends at its real position; it starts (dx, dy) away from it (positive y is up). Level 2 and up.
function Anim.slide(frame, dx, dy, seconds)
    local st = states[frame]
    if Anim.level < 2 or type(seconds) ~= "number" or seconds <= 0 then
        if st and st.slide then
            stop(st.slide.group)
        end
        return
    end
    st = st or stateOf(frame)
    local f = st.slide
    if not f then
        local group = frame:CreateAnimationGroup()
        f = { group = group, move = group:CreateAnimation("Translation") }
        f.move:SetSmoothing("OUT")
        st.slide = f
    end
    stop(f.group)
    f.move:SetOffset(dx, dy)
    f.move:SetDuration(seconds)
    -- played backwards: from the offset position to the real one
    f.group:Play(true)
end

-- A level change settles whatever is running to its end state.
local function onPerf()
    local level = Perf.k.animLevel
    Anim.level = level
    for region, st in pairs(states) do
        if level < 2 then
            if st.flash and st.flash.group:IsPlaying() then
                st.flash.group:Stop()
                region:SetAlpha(st.flash.base)
            end
            if st.slide then
                stop(st.slide.group)
            end
            if st.pulsing and st.pulse and st.pulse.group:IsPlaying() then
                st.pulse.group:Stop()
                region:SetAlpha(1)
            end
        elseif st.pulsing and not (st.pulse and st.pulse.group:IsPlaying()) then
            region:SetAlpha(st.pulseBase)
            startPulse(region, st)
        end
        -- last: an explicit fade target wins over the static pulse alpha
        if level < 1 and st.fade and st.fade.group:IsPlaying() then
            st.fade.group:Stop()
            region:SetAlpha(st.fade.target)
        end
    end
end
E.On("ZUI_PERF_CHANGED", onPerf, "design")
