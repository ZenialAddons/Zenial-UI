local ADDON, ns = ...

-- Notifications: the preview stage of the settings page (N-04).
-- Stand-in icons that play the real effects and sounds of the service (Notify.Preview), so a setting can be judged
-- on the page. The stage plays whether notifications are switched on or not and stops everything when it is hidden.
local D, E, L, Notify, FX, DB = ns.D, ns.E, ns.L, ns.Notify, ns.FX, ns.DB
local Kit = ns.Config.Kit

local Stage = {}
Notify.Stage = Stage

local HOLD = 3 -- seconds the proc glow runs before it stops by itself
local COUNT = 3 -- seconds the expiry preview counts down
local serial = 0
local FALLBACK = "Interface\\Icons\\INV_Misc_QuestionMark"
local ICON_SIZE = 44
local COL_W, COL_GAP, STAGE_H = 160, 16, 140

local icons = setmetatable({}, { __mode = "k" }) -- every stand-in icon that was made (weak: pages keep their own)

-- What the first two stand-in icons show, when the addon has it: the first watched ability, a proc it has seen.
-- { owner (a function returning the table), method }. The third (an expiring buff) is a fixed buff icon.
local SOURCES = {
    { function() return ns.CD and ns.CD.Watch end, "List" },
    { function() return ns.CD and ns.CD.Watch end, "Procs" },
}
local STAND_IN = { [3] = "Interface\\Icons\\Spell_Holy_WordFortitude" }

local function first(n)
    local source = SOURCES[n]
    local owner = source and source[1]()
    local fn = type(owner) == "table" and owner[source[2]]
    if type(fn) == "function" then
        local ok, list = pcall(fn)
        local entry = ok and type(list) == "table" and list[1]
        if type(entry) == "table" and entry.icon then
            return entry
        end
    end
end

-- Texture and name of the n-th stand-in; its fixed icon (or the question mark) and nil while there is none.
function Stage.Sample(n)
    local entry = first(n)
    if entry then
        return entry.icon, entry.name
    end
    return STAND_IN[n] or FALLBACK
end

-- One stand-in icon: a frame with the picture that the effects play on.
function Stage.Icon(parent, size)
    local icon = {}
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(size or ICON_SIZE, size or ICON_SIZE)
    icon.frame = f
    icon.tex = f:CreateTexture(nil, "ARTWORK")
    icon.tex:SetAllPoints(f)
    icon.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    icon.tex:SetTexture(FALLBACK)
    icons[icon] = true
    return icon
end

-- The expiry warning of the game is the colour of the aura's time text: this is that, counted down on the icon. The
-- thresholds are the ones of the aura module when it is there (the preview shows them whatever the switches say).
local function thresholds()
    local warn = ns.Auras and ns.Auras.Warn
    if type(warn) == "table" and type(warn.ExpireAt) == "function" and type(warn.DangerAt) == "function" then
        return warn.ExpireAt(), warn.DangerAt()
    end
    local at = DB.Get("notify.expireAt")
    if type(at) ~= "number" or at < 1 then
        at = 5
    end
    return at, math.min(3, at / 2)
end

local function expireColor(seconds)
    local warn = ns.Auras and ns.Auras.Warn
    if type(warn) == "table" and type(warn.ColorFor) == "function" then
        local r, g, b = warn.ColorFor(seconds)
        if r then
            return r, g, b
        end
    end
    local at, danger = thresholds()
    if seconds <= danger then
        return D.color("danger")
    elseif seconds <= at then
        return D.color("warning")
    end
    return D.color("text")
end

function Stage.Stop(icon)
    icon.token = (icon.token or 0) + 1
    FX.Stop(icon.frame)
    if icon.ticker then
        E.Cancel(icon.ticker)
        icon.ticker = nil
    end
    if icon.time then
        icon.time:Hide()
    end
end

-- Counts a time text down from a little above the warning threshold to 0 in COUNT seconds.
local function playExpire(icon)
    if not icon.time then
        icon.time = Kit.Text(icon.frame, "strong", "small", "text", "CENTER")
        icon.time:SetPoint("CENTER", icon.frame, "CENTER", 0, 0)
    end
    if not icon.key then
        serial = serial + 1
        icon.key = "ZUI_notifyExpire" .. serial
    end
    local at = thresholds()
    local from = math.ceil(at) + 2
    local started = GetTime()
    local function paint(seconds)
        icon.time:SetText(tostring(math.max(0, math.ceil(seconds))))
        icon.time:SetTextColor(expireColor(seconds))
    end
    paint(from)
    icon.time:Show()
    icon.ticker = icon.key
    E.Every(icon.key, 0.1, function()
        local elapsed = GetTime() - started
        if elapsed >= COUNT then
            Stage.Stop(icon)
            return
        end
        paint(from * (1 - elapsed / COUNT))
    end)
    return true
end

-- Plays the notification of `kind` on the icon. A proc glow would run on, so it stops after HOLD seconds, or when the
-- icon is played again. "expire" has no effect of the service: it counts a time text down. Returns true when something
-- was played.
function Stage.Play(kind, icon)
    if type(icon) ~= "table" or not icon.frame then
        return false
    end
    Stage.Stop(icon)
    if kind == "expire" then
        return playExpire(icon)
    end
    local token = icon.token
    local played = Notify.Preview(kind, icon.frame)
    if kind == "proc" then
        C_Timer.After(HOLD, function()
            if icon.token == token then
                FX.Stop(icon.frame)
            end
        end)
    end
    return played
end

-- Stops every effect of every stand-in icon (page hidden, window closed).
function Stage.StopAll()
    for icon in pairs(icons) do
        Stage.Stop(icon)
    end
end

-- The stage -------------------------------------------------------------------------------------------------------------------------

local Obj = {}
Obj.__index = Obj

local SLOTS = {
    { kind = "reset", button = L("Reset", "Reset"), caption = L("Abklingzeit", "Cooldown") },
    { kind = "proc", button = L("Proc", "Proc"), caption = L("Proc", "Proc") },
    { kind = "expire", button = L("Läuft ab", "Expiring"), caption = L("Stärkung", "Buff") },
}

-- Takes the pictures and names of the watched abilities (or the stand-ins) again.
function Obj:Refresh()
    for i = 1, #self.cols do
        local col = self.cols[i]
        local texture, name = Stage.Sample(i)
        col.icon.tex:SetTexture(texture)
        col.label:SetText(name or SLOTS[i].caption)
    end
end

function Obj:Stop()
    for i = 1, #self.cols do
        Stage.Stop(self.cols[i].icon)
    end
end

-- Plays the reset recipe on the first icon (a click on an intensity card).
function Obj:PlayReset()
    return Stage.Play("reset", self.cols[1].icon)
end

-- A panel with three icons, each with a caption and the button that plays its notification.
function Stage.New(parent)
    local s = setmetatable({ cols = {} }, Obj)
    local f = CreateFrame("Frame", nil, parent)
    D.panel(f, { surface = "panel", shadow = false })
    s.frame = f
    local inner = CreateFrame("Frame", nil, f)
    inner:SetSize(3 * COL_W + 2 * COL_GAP, STAGE_H)
    inner:SetPoint("CENTER", f, "CENTER", 0, 0)
    for i = 1, #SLOTS do
        local slot = SLOTS[i]
        local col = CreateFrame("Frame", nil, inner)
        col:SetSize(COL_W, STAGE_H)
        col:SetPoint("TOPLEFT", inner, "TOPLEFT", (i - 1) * (COL_W + COL_GAP), 0)
        local icon = Stage.Icon(col, ICON_SIZE)
        icon.frame:SetPoint("TOP", col, "TOP", 0, -18)
        local label = Kit.Text(col, "body", "small", "muted", "CENTER")
        label:SetPoint("TOP", col, "TOP", 0, -70)
        label:SetWidth(COL_W - 10)
        label:SetWordWrap(false)
        local button = Kit.Button(col)
        button.frame:SetPoint("TOP", col, "TOP", 0, -96)
        button:Configure({ label = slot.button, run = function()
            Stage.Play(slot.kind, icon)
        end })
        s.cols[i] = { frame = col, icon = icon, label = label, button = button, kind = slot.kind }
    end
    f:SetScript("OnHide", function()
        s:Stop()
    end)
    s:Refresh()
    return s
end

Stage.HEIGHT = STAGE_H
