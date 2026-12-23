local ADDON, ns = ...

local D, L, RM = ns.D, ns.L, ns.RM

local type, pairs, floor, max = type, pairs, math.floor, math.max

-- The four reminder bars: layout items "reminders1".."reminders4", each a row (or column) of icons like the cooldown groups
-- (D.icon in the chosen design, the same growth and wrapping). The holder has the size of one full line, so the editor box
-- shows where the icons go; a bar without a reminder shows nothing. Plain frames only (nothing protected): showing, hiding
-- and moving the icons is allowed in combat.
--
-- The states are told apart without colour: missing = grey icon; expiring = the swipe of the time left (the client's countdown
-- numbers, or the number of charges left); higher rank = an arrow badge; group = a group badge with the number of members.
-- The border carries the colour of the state on top. Every icon can tell which entry it shows (Bars.IconEntry).
local Bars = {}
RM.Bars = Bars

local bars = {}
Bars.list = bars

local SAMPLES = 4
local BADGE = 0.42 -- badge size relative to the icon

-- Set when an icon got another entry or spell, moved, came or went: the end of the render tells the click buttons.
local changed = false

-- Top centre of the HUD, below the screen edge where nothing of the interface sits; one line under the other. Reminders are
-- what to do before a fight, so they stay out of the combat area around the character and the action bars.
local PLACE = {
    { point = "TOP", anchor = "hud", x = 0, y = -110 },
    { point = "TOP", anchor = "hud", x = 0, y = -156 },
    { point = "TOP", anchor = "hud", x = 0, y = -202 },
    { point = "TOP", anchor = "hud", x = 0, y = -248 },
}
Bars.PLACE = PLACE

local STATE_COLOR = { missing = "danger", expiring = "warning", rank = "info", group = "success" }
local STATE_BADGE = { rank = "up", group = "group" }
local STATE_TEXT = {
    missing = { "Fehlt", "Missing" },
    expiring = { "Läuft bald ab", "Running out soon" },
    rank = { "Höherer Rang verfügbar", "Higher rank available" },
    group = { "Fehlt Gruppenmitgliedern", "Missing on group members" },
}

-- Size of the holder: one full line of `perRow` icons.
function Bars.Dimensions(n)
    local size, spacing, per, growth = RM.Geometry(n)
    local along = per * size + (per - 1) * spacing
    if growth == "RIGHT" or growth == "LEFT" then
        return along, size
    end
    return size, along
end

-- Sample items of the editor preview (one of each state).
local SAMPLE_ITEMS = {
    { key = "sample1", state = "missing", icon = "Interface\\Icons\\Spell_Holy_WordFortitude", title = { "Beispiel: fehlt", "Sample: missing" } },
    { key = "sample2", state = "expiring", icon = "Interface\\Icons\\Spell_Holy_MagicalSentry", left = 42,
        title = { "Beispiel: läuft ab", "Sample: running out" } },
    { key = "sample3", state = "rank", icon = "Interface\\Icons\\Spell_Nature_Regeneration", title = { "Beispiel: höherer Rang", "Sample: higher rank" } },
    { key = "sample4", state = "group", icon = "Interface\\Icons\\Spell_Holy_PrayerOfFortitude", count = 3,
        title = { "Beispiel: Gruppe", "Sample: group" } },
}

-- Tooltip and clicks ---------------------------------------------------------------------------------------------------------

local function tooltip()
    local tip = _G.GameTooltip
    if type(tip) == "table" and type(tip.SetOwner) == "function" then
        return tip
    end
end

-- The tooltip of an icon, at `owner` (the icon, or the click button over it, Auras/WarnClick.lua); `cast` adds the left click.
function Bars.Tooltip(icon, owner, cast)
    local tip = tooltip()
    local state = icon.zuiState
    if not tip or not state then
        return
    end
    tip:SetOwner(owner or icon, "ANCHOR_TOP")
    tip:SetText(icon.zuiTitle or "")
    local t = STATE_TEXT[state]
    if t then
        tip:AddLine(L(t[1], t[2]), 1, 1, 1, true)
    end
    if icon.zuiCount and icon.zuiCount > 0 then
        tip:AddLine(string.format(L("%d Gruppenmitglieder in Reichweite ohne diese Stärkung",
            "%d group members in range without this buff"), icon.zuiCount), 1, 1, 1, true)
    end
    if cast then
        tip:AddLine(L("Linksklick: wirken", "Left click: cast"), D.color("muted"))
    end
    if not icon.zuiSample then
        tip:AddLine(L("Rechtsklick: bis zum nächsten Anmelden ausblenden", "Right click: hide until the next login"),
            D.color("muted"))
    end
    tip:Show()
end

local function onEnter(self)
    Bars.Tooltip(self, self, false)
end

local function onLeave()
    local tip = tooltip()
    if tip and tip.Hide then
        tip:Hide()
    end
end

-- The right click on an icon (or on the click button over it): this entry stays away until the next login.
function Bars.IgnoreIcon(icon)
    if icon.zuiKey and not icon.zuiSample and ns.Reminders and ns.Reminders.Ignore then
        onLeave()
        ns.Reminders.Ignore(icon.zuiKey)
    end
end

local function onMouseUp(self, button)
    if button == "RightButton" then
        Bars.IgnoreIcon(self)
    end
end

-- Icons ----------------------------------------------------------------------------------------------------------------------

local function familyFrame(aux)
    if ns.Auras and ns.Auras.FamilyIconFrame then -- the aura module owns the drawing; without it the icon keeps its frame
        ns.Auras.FamilyIconFrame(aux.icon)
    end
end

-- What an icon of D.icon gets on top (the bars and the group buff button): the frame of the design family, and the badge, a small
-- dark plate with a glyph in the top left corner.
function Bars.Dress(icon)
    local badge = CreateFrame("Frame", nil, icon)
    badge:EnableMouse(false)
    badge:SetFrameLevel(icon:GetFrameLevel() + 2)
    badge.bg = badge:CreateTexture(nil, "ARTWORK", nil, 1)
    badge.bg:SetAllPoints(badge)
    badge.glyph = badge:CreateTexture(nil, "ARTWORK", nil, 2)
    badge.glyph:SetPoint("TOPLEFT", badge, "TOPLEFT", 1, -1)
    badge.glyph:SetPoint("BOTTOMRIGHT", badge, "BOTTOMRIGHT", -1, 1)
    badge:Hide()
    icon.zuiBadge = badge
    local aux = { icon = icon }
    icon.zuiAux = aux -- the registry holds its keys weakly: the icon keeps the restyle object alive
    D.register(aux, familyFrame)
    familyFrame(aux)
end

local function newIcon(parent, size)
    local icon = D.icon(parent, size)
    icon.count:SetText("")
    local cd = icon.cd
    if cd.SetReverse then
        cd:SetReverse(true) -- the swipe shows the time that is left
    end
    Bars.Dress(icon)
    icon:EnableMouse(true)
    icon:SetScript("OnEnter", onEnter)
    icon:SetScript("OnLeave", onLeave)
    icon:SetScript("OnMouseUp", onMouseUp)
    icon:Hide()
    return icon
end

local function paintBorder(icon, state)
    local r, g, b = D.color(STATE_COLOR[state] or "line")
    for _, line in pairs(icon.border) do
        line:SetColorTexture(r, g, b, 1)
    end
end

-- glyph nil: no badge.
function Bars.Badge(icon, glyph, colorKey, size)
    local badge = icon.zuiBadge
    if not glyph then
        badge:Hide()
        return
    end
    local s = max(10, floor(size * BADGE + 0.5))
    badge:SetSize(s, s)
    badge:ClearAllPoints()
    badge:SetPoint("TOPLEFT", icon, "TOPLEFT", 0, 0)
    local r, g, b = D.color("bg")
    badge.bg:SetColorTexture(r, g, b, 0.85)
    D.setIcon(badge.glyph, glyph)
    badge.glyph:SetVertexColor(D.color(colorKey))
    badge:Show()
end

-- Draws one item on an icon. Only what changed is touched: the swipe is set once per expiry.
local function draw(icon, cfg, size, key, state, texture, title, expires, window, charges, count, cast, rec, sample)
    if icon.zuiKey ~= key or icon.zuiCast ~= cast or icon.zuiState ~= state then
        changed = true
    end
    if icon.zuiKey ~= key or icon.zuiTexture ~= texture then
        icon.tex:SetTexture(texture)
        icon.zuiTexture = texture
    end
    icon.zuiKey, icon.zuiTitle, icon.zuiCast, icon.zuiRec, icon.zuiSample = key, title, cast, rec, sample
    icon.zuiCount = count
    if icon.zuiState ~= state or icon.zuiPainted ~= size then
        icon.zuiState, icon.zuiPainted = state, size
        local grey = state == "missing"
        icon.tex:SetDesaturated(grey)
        if grey then
            icon.tex:SetVertexColor(0.7, 0.7, 0.7)
        else
            icon.tex:SetVertexColor(1, 1, 1)
        end
        paintBorder(icon, state)
        Bars.Badge(icon, STATE_BADGE[state], STATE_COLOR[state], size)
    end
    local cd = icon.cd
    if state == "expiring" and expires and window and window > 0 then
        if icon.zuiExpires ~= expires or icon.zuiWindow ~= window then
            icon.zuiExpires, icon.zuiWindow = expires, window
            cd:SetCooldown(expires - window, window)
        end
    elseif icon.zuiExpires then
        icon.zuiExpires, icon.zuiWindow = nil, nil
        cd:Clear()
    end
    if cd.SetHideCountdownNumbers then
        cd:SetHideCountdownNumbers(cfg.showCountdown ~= true)
    end
    local number = charges or count
    if icon.zuiNumber ~= number then
        icon.zuiNumber = number
        if number then
            icon.count:SetFormattedText("%d", number)
        else
            icon.count:SetText("")
        end
    end
end

-- Bars ------------------------------------------------------------------------------------------------------------------------

local function spec(b, w, h)
    return { title = RM.Title(b.n), group = "reminders", size = { w, h }, default = PLACE[b.n], resizable = false,
        protected = false }
end

-- Registers the item again whenever its size or title changed (the layout moves the holder, never the module).
local function report(b)
    local w, h = Bars.Dimensions(b.n)
    local title = RM.Title(b.n)
    if w ~= b.w or h ~= b.h or title ~= b.title then
        b.w, b.h, b.title = w, h, title
        b.holder = ns.Layout.Register(b.id, spec(b, w, h))
    end
end

local function create(n)
    local b = { n = n, key = RM.KEY[n], id = "reminders" .. n, icons = {}, shown = 0, w = 0, h = 0, preview = false, on = false }
    local w, h = Bars.Dimensions(n)
    b.w, b.h, b.title = w, h, RM.Title(n)
    b.holder = ns.Layout.Register(b.id, spec(b, w, h))
    local content = CreateFrame("Frame", nil, b.holder)
    content:SetAllPoints(b.holder)
    b.content = content
    bars[n] = b
    ns.Visibility.Attach(b.id, {
        frame = content, preview = function() return b.preview end,
        read = function()
            local cfg = RM.BarCfg(n)
            return cfg and cfg.visibility or "always"
        end,
    })
    return b
end

-- Places the first `count` icons from the start corner, wrapping after perRow; hides the rest.
local function place(b, count)
    local size, spacing, per, growth = RM.Geometry(b.n)
    local step = size + spacing
    local content, icons = b.content, b.icons
    for i = 1, count do
        local icon = icons[i]
        local j = i - 1
        local along, across = j % per, floor(j / per)
        local point, x, y
        if growth == "RIGHT" then
            point, x, y = "TOPLEFT", along * step, -across * step
        elseif growth == "LEFT" then
            point, x, y = "TOPRIGHT", -along * step, -across * step
        elseif growth == "DOWN" then
            point, x, y = "TOPLEFT", across * step, -along * step
        else
            point, x, y = "BOTTOMLEFT", across * step, along * step
        end
        if icon.zuiAt ~= j or icon.zuiStep ~= step or icon.zuiGrowth ~= growth then
            changed = true
            icon.zuiAt, icon.zuiStep, icon.zuiGrowth = j, step, growth
            icon:ClearAllPoints()
            icon:SetPoint(point, content, point, x, y)
        end
        if not icon:IsShown() then
            changed = true
            icon:Show()
        end
    end
    for i = count + 1, #icons do
        local icon = icons[i]
        if icon:IsShown() then
            changed = true
            icon:Hide()
        end
        icon.zuiKey, icon.zuiState, icon.zuiRec, icon.zuiCast = nil, nil, nil, nil
    end
    b.shown = count
end

local function iconAt(b, i, size)
    local icon = b.icons[i]
    if not icon then
        icon = newIcon(b.content, size)
        b.icons[i] = icon
    end
    if icon.zuiSize ~= size then
        icon.zuiSize = size
        icon:SetSize2(size)
        icon.zuiPainted = nil
    end
    return icon
end

-- Shows the result of an evaluation (ctx.items[1..ctx.n]) on the bars; while previewing every bar shows its samples.
function Bars.Render(ctx, read)
    for n = 1, RM.BARS do
        local b = bars[n]
        if b and b.on then
            local cfg = RM.BarCfg(n)
            local size = RM.Geometry(n)
            local count = 0
            if b.preview then
                for i = 1, SAMPLES do
                    local s = SAMPLE_ITEMS[i]
                    local now = read and read.now() or 0
                    count = count + 1
                    local icon = iconAt(b, count, size)
                    local expires = s.left and (icon.zuiSampleAt or now + s.left) or nil
                    icon.zuiSampleAt = expires
                    draw(icon, cfg, size, s.key, s.state, s.icon, L(s.title[1], s.title[2]), expires, s.left and 60 or nil,
                        nil, s.count, nil, nil, true)
                end
            elseif ctx then
                local key = b.key
                for i = 1, ctx.n do
                    local item = ctx.items[i]
                    if item.bar == key then
                        count = count + 1
                        local icon = iconAt(b, count, size)
                        local rec = item.rec
                        if icon.zuiKey ~= rec.key then
                            icon.zuiTitleText, icon.zuiIconTex = RM.Eval.Title(read, rec), RM.Eval.Icon(read, rec)
                        end
                        icon.zuiSampleAt = nil
                        draw(icon, cfg, size, rec.key, item.state, icon.zuiIconTex, icon.zuiTitleText, item.expires, item.window,
                            item.charges, item.count, item.cast, rec, false)
                    end
                end
            end
            place(b, count)
        end
    end
    if changed then
        changed = false
        ns.E.Fire("ZUI_REMINDER_ICONS_CHANGED")
    end
end

-- The icon of an entry that a bar shows right now, or nil.
function Bars.IconOf(key)
    for n = 1, RM.BARS do
        local b = bars[n]
        if b and b.on and not b.preview then
            for i = 1, b.shown do
                local icon = b.icons[i]
                if icon.zuiKey == key then
                    return icon
                end
            end
        end
    end
end

-- What an icon stands for: the entry key, the spell a click would cast (nil for weapons and consumables), the catalogue
-- record ({ key, data, section, bar }) and the state; nil for an empty icon or a sample.
function Bars.IconEntry(icon)
    if type(icon) ~= "table" or not icon.zuiKey or icon.zuiSample then
        return nil
    end
    return icon.zuiKey, icon.zuiCast, icon.zuiRec, icon.zuiState
end

-- Calls fn(icon, key, spell, rec, n) for every icon that shows a reminder now (n = the number of its bar).
function Bars.ForEachIcon(fn)
    for n = 1, RM.BARS do
        local b = bars[n]
        if b and b.on and not b.preview then
            for i = 1, b.shown do
                local icon = b.icons[i]
                if icon.zuiKey and not icon.zuiSample then
                    fn(icon, icon.zuiKey, icon.zuiCast, icon.zuiRec, n)
                end
            end
        end
    end
end

-- Switching ---------------------------------------------------------------------------------------------------------------------

-- An enabled bar has frames; a bar that never was enabled has none and no layout item.
function Bars.Start(n)
    local cfg = RM.BarCfg(n)
    if not cfg or cfg.enabled ~= true then
        Bars.Stop(n)
        return
    end
    local b = bars[n] or create(n)
    b.on = true
    report(b)
    b.content:Show()
    ns.Visibility.Refresh(b.id)
end

function Bars.Stop(n)
    local b = bars[n]
    if b and b.on then
        b.on = false
        place(b, 0)
        b.content:Hide()
    end
end

function Bars.StartAll()
    for n = 1, RM.BARS do
        Bars.Start(n)
    end
end

function Bars.StopAll()
    for n = 1, RM.BARS do
        Bars.Stop(n)
        local b = bars[n]
        if b then
            b.preview = false
        end
    end
end

-- The samples of the editor (out of combat only; the module decides).
function Bars.SetPreview(on)
    for n = 1, RM.BARS do
        local b = bars[n]
        if b then
            if b.preview ~= on then
                b.preview = on
                for i = 1, #b.icons do
                    b.icons[i].zuiKey, b.icons[i].zuiSampleAt = nil, nil
                end
            end
            ns.Visibility.Refresh(b.id)
        end
    end
end

-- A setting below modules.reminders.bars.<n> changed.
function Bars.Setting(n, key)
    if key == "enabled" then
        Bars.Start(n)
        return
    end
    local b = bars[n]
    if not b or not b.on then
        return
    end
    if key == "visibility" then
        ns.Visibility.Refresh(b.id)
        return
    end
    report(b)
    for i = 1, #b.icons do
        local icon = b.icons[i]
        icon.zuiAt, icon.zuiPainted = nil, nil
    end
end

-- The theme or the design changed: D.icon restyles itself (and resets the border); the state colours come back.
function Bars.Restyle()
    for n = 1, RM.BARS do
        local b = bars[n]
        if b then
            for i = 1, #b.icons do
                b.icons[i].zuiPainted = nil
            end
        end
    end
end

-- Alpha only (ns.Visibility steers the content frame).
function Bars.Alpha()
    for n = 1, RM.BARS do
        local b = bars[n]
        if b and b.on then
            ns.Visibility.Refresh(b.id)
        end
    end
end
