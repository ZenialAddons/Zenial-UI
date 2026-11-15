local ADDON, ns = ...

-- Notifications: the preview stage of the settings page (N-04).
-- Stand-in icons that play the real effects and sounds of the service (Notify.Preview), so a setting can be judged
-- on the page. The stage plays whether notifications are switched on or not and stops everything when it is hidden.
local D, L, Notify, FX = ns.D, ns.L, ns.Notify, ns.FX
local Kit = ns.Config.Kit

local Stage = {}
Notify.Stage = Stage

local HOLD = 3 -- seconds a lasting preview (proc glow, expiry pulse) runs before it stops by itself
local FALLBACK = "Interface\\Icons\\INV_Misc_QuestionMark"
local ICON_SIZE = 44
local COL_W, COL_GAP, STAGE_H = 160, 16, 140

local icons = setmetatable({}, { __mode = "k" }) -- every stand-in icon that was made (weak: pages keep their own)

-- The watched abilities of the player's class (the service of the cooldown module), empty when it is not there.
local function watched()
    local watch = ns.CD and ns.CD.Watch
    if type(watch) == "table" and type(watch.List) == "function" then
        local ok, list = pcall(watch.List)
        if ok and type(list) == "table" then
            return list
        end
    end
    return {}
end

-- Texture and name of the n-th watched ability; the question mark and nil while there is none.
function Stage.Sample(n)
    local entry = watched()[n]
    if type(entry) == "table" and entry.icon then
        return entry.icon, entry.name
    end
    return FALLBACK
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

function Stage.Stop(icon)
    icon.token = (icon.token or 0) + 1
    FX.Stop(icon.frame)
end

-- Plays the notification of `kind` on the icon. A proc glow or an expiry pulse would run on, so they stop after
-- HOLD seconds, or when the icon is played again. Returns true when something was played.
function Stage.Play(kind, icon)
    if type(icon) ~= "table" or not icon.frame then
        return false
    end
    Stage.Stop(icon)
    local token = icon.token
    local played = Notify.Preview(kind, icon.frame)
    if kind == "proc" or kind == "expire" then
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
