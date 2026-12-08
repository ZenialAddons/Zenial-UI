local ADDON, ns = ...

local C, D, DB, E, L, Config, Schema, Controls, Dots = ns.C, ns.D, ns.DB, ns.E, ns.L, ns.Config, ns.Schema, ns.Controls, ns.Dots
local Kit = Config.Kit
local W = Dots.Widget
if not W then
    return -- without the display there is nothing to preview
end

local floor = math.floor

-- The settings page of the DoT forecast: a preview stage with two sample bars (the real widget fed with plain numbers) and the
-- controls of modules.dots. The module switch sits in the page header next to the title. The page is a Kit page so that the
-- stage can sit on top; every setting has exactly one control and is listed in `items` for the search.
Schema.Page({ id = "dots", order = 210, icon = "curse", module = "dots",
    title = L("DoT-Prognose", "DoT forecast"),
    desc = L("Zeigt an gegnerischen Lebensbalken, wie viel Schaden deine DoTs noch verursachen.",
        "Shows on enemy health bars how much damage your DoTs will still deal.") })

local P = "modules.dots."

-- Preview stage -------------------------------------------------------------------------------------------------------------

local Stage = {}
Stage.__index = Stage
Dots.Stage = Stage

local KEY = "dots.stage"
local STEP, FIGHT_END = 0.25, 14
local MAX = 1000
local STAGE_H = 138
local ICON, ICON_Y = 28, 96
local ICONS = { [32] = 136207, [4] = 135817, [8] = 136096 } -- spell icon files by school
local CAST = 1.5 -- assumed cast time of a new cast (as in Refresh.lua: at least the global cooldown)
local PLAIN = 30 -- damage per second from other sources in the simulated fight

-- Idle picture: the left bar is not lethal, the right one is.
local IDLE = {
    { health = 620, list = { { amount = 140, school = 32 }, { amount = 80, school = 4 } } },
    { health = 180, list = { { amount = 150, school = 32 }, { amount = 90, school = 8 } } },
}

-- The three DoTs of the simulated fight, applied one after another: total damage = ticks * (total / ticks).
local FIGHT = {
    { school = 32, start = 1, interval = 2, ticks = 6, tick = 40 },
    { school = 4, start = 3, interval = 1.5, ticks = 6, tick = 35 },
    { school = 8, start = 5, interval = 1, ticks = 9, tick = 20 },
}

-- Health and the remaining damage of the dots (a list of samples) at second t of the fight. Deterministic.
local function fightAt(t)
    local dealt, list = 0, {}
    for i = 1, #FIGHT do
        local d = FIGHT[i]
        if t >= d.start then
            local done = math.min(d.ticks, floor((t - d.start) / d.interval + 1e-9))
            dealt = dealt + done * d.tick
            local left = (d.ticks - done) * d.tick
            if left > 0 then
                list[#list + 1] = { amount = left, school = d.school }
            end
        end
    end
    return math.max(0, MAX - PLAIN * t - dealt), list
end

-- Does the renew mark show for the dot at second t? Only while it runs and a new cast would land at its end or before.
local function renewAt(d, t)
    local stop = d.start + d.ticks * d.interval -- the last tick (fightAt: the first one comes one interval after the start)
    return t >= d.start and t < stop and stop - t <= CAST
end

local stages = setmetatable({}, { __mode = "k" })

local function newSide(parent, x, y, width, height, place, caption)
    local side = {}
    local text = Kit.Text(parent, "body", "small", "muted")
    text:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -10)
    text:SetText(caption)
    side.caption = text
    local bar = D.bar(parent, { kind = "health" })
    bar:SetSize(width, height)
    bar:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
    D.barColor(bar, D.tint(D.color("danger")))
    D.setBar(bar, MAX, MAX)
    side.bar = bar
    local w = W.New(parent, bar, { place = place, kind = "stage" })
    if w then
        W.Size(w, width, height)
        W.Style(w)
    end
    side.widget = w
    return side
end

local function paintSide(side, health, list)
    D.setBar(side.bar, health, MAX)
    local w = side.widget
    if not w then
        return
    end
    if health > 0 and #list > 0 then
        W.Style(w)
        W.Preview(w, health, MAX, Dots.Sample(list))
    else
        W.Hide(w)
    end
end

-- The sample spell icons: one per dot of the fight, with the mark of the action buttons (AB.PaintRefresh).
local function newIcons(parent, caption)
    local icons = {}
    local text = Kit.Text(parent, "body", "small", "muted")
    text:SetPoint("TOPLEFT", parent, "TOPLEFT", 24, -(ICON_Y - 14))
    text:SetText(caption)
    icons.caption = text
    for i = 1, #FIGHT do
        local f = CreateFrame("Frame", nil, parent)
        f:SetSize(ICON, ICON)
        f:SetPoint("TOPLEFT", parent, "TOPLEFT", 24 + (i - 1) * (ICON + 8), -ICON_Y)
        D.panel(f, { surface = "panel", shadow = false })
        local tex = f:CreateTexture(nil, "ARTWORK")
        tex:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
        tex:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, 1)
        tex:SetTexture(ICONS[FIGHT[i].school])
        tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        local host = CreateFrame("Frame", nil, f)
        host:SetAllPoints(f)
        host:SetFrameLevel(f:GetFrameLevel() + 3)
        host:Hide()
        icons[i] = { frame = f, button = { zuiRefreshHost = host } }
    end
    return icons
end

-- t: the second of the fight (nil: idle picture); a dead target has nothing to renew
local function paintIcons(icons, t, health)
    local wanted = t ~= nil and (health or 0) > 0 and DB.Get(P .. "refresh") == true
    local AB = ns.AB
    for i = 1, #icons do
        local b = icons[i].button
        local on = wanted and renewAt(FIGHT[i], t) or false
        if b.zuiRefresh ~= on then
            b.zuiRefresh = on
            if AB and AB.PaintRefresh then
                AB.PaintRefresh(b)
            end
        end
    end
end

-- Draws both bars for the current picture (idle or the moment of the fight) with the current settings.
function Stage:Paint()
    local fight = self.fight
    local health, list
    if fight then
        health, list = fightAt(fight.t)
    end
    for i = 1, #self.sides do
        if fight then
            paintSide(self.sides[i], health, list)
        else
            paintSide(self.sides[i], IDLE[i].health, IDLE[i].list)
        end
    end
    paintIcons(self.icons, fight and fight.t or nil, health)
end

-- Back to the idle picture; the ticker exists only while a fight plays.
function Stage:Stop()
    E.Cancel(KEY)
    if self.fight then
        self.fight = nil
        self:Paint()
    end
end

function Stage:Play()
    if C.inCombat() then
        return false
    end
    self.fight = { t = 0 }
    self:Paint()
    E.Every(KEY, STEP, function()
        local fight = self.fight
        if not fight then
            E.Cancel(KEY)
            return
        end
        fight.t = fight.t + STEP
        if fight.t >= FIGHT_END then
            self:Stop()
        else
            self:Paint()
        end
    end)
    return true
end

function Stage.New(parent)
    local s = setmetatable({ sides = {} }, Stage)
    local f = CreateFrame("Frame", nil, parent)
    D.panel(f, { surface = "panel", shadow = false })
    s.frame = f
    s.sides[1] = newSide(f, 24, 46, 220, 22, "top", L("Ziel", "Target"))
    s.sides[2] = newSide(f, 300, 51, 140, 12, "right", L("Namensplakette", "Nameplate"))
    s.icons = newIcons(f, L("Aktionsleiste", "Action bar"))
    s.row = CreateFrame("Frame", nil, parent)
    s.button = Kit.Button(s.row)
    s.button.frame:SetPoint("LEFT", s.row, "LEFT", 0, 0)
    s.button:Configure({ label = L("Kampf zeigen", "Show a fight"), run = function()
        s:Play()
    end })
    f:SetScript("OnHide", function()
        s:Stop()
    end)
    stages[s] = true
    s:Paint()
    return s
end

-- A restyle (settings, module state) draws every visible stage again.
W.OnRestyle(function()
    for s in pairs(stages) do
        if s.frame:IsVisible() then
            s:Paint()
        end
    end
end)

Stage.HEIGHT = STAGE_H

-- Page ----------------------------------------------------------------------------------------------------------------------

local function skullOff()
    return DB.Get(P .. "skull") ~= true
end

local function modes()
    return {
        { "total", L("Gesamter Schaden", "Total damage") },
        { "split", L("Einzelne DoTs in Farbe", "Each DoT in its colour") },
        { "kill", L("Nur Todesprognose", "Kill forecast only") },
    }
end

local function numberPlaces()
    return {
        { "right", L("Rechts vom Totenkopf", "Right of the skull") },
        { "inside", L("Im Balken", "Inside the bar") },
        { "above", L("Über dem Totenkopf", "Above the skull") },
    }
end

local function cautions()
    return {
        { "careful", L("Vorsichtig", "Careful") },
        { "normal", L("Normal", "Normal") },
    }
end

-- Creates the settings row of a path once (a pooled control of the schema pages) and remembers it on the page.
local function control(page, section, kind, def)
    local c = Controls.Acquire(kind, page.scroll.child)
    c.frame:Hide()
    local item = { c = c, def = def }
    page.items[#page.items + 1] = item
    section.items[#section.items + 1] = item
    page.ui.paths[def.path] = c
    return item
end

local function isHidden(def)
    return type(def.hidden) == "function" and def.hidden() == true
end

local function place(page, item)
    local c = item.c
    c:Bind(item.def)
    c.frame:Show()
    c.frame.zuiFlat = c.height
    page.flow:Row(c.frame, c.height)
end

local function layout(p)
    for i = 1, #p.items do
        p.items[i].c.frame:Hide()
    end
    p.headers:Reset()
    p.flow:Row(p.stage.frame, Stage.HEIGHT)
    p.flow:Gap(8)
    p.flow:Row(p.stage.row, Kit.BUTTON_H)
    p.flow:Gap(8)
    for i = 1, #p.sections do
        local section = p.sections[i]
        local h = p.headers:Next()
        h:Set(section.title)
        p.flow:Row(h.frame, 38)
        for k = 1, #section.items do
            if not isHidden(section.items[k].def) then
                place(p, section.items[k])
            end
        end
    end
    p.hiddenKey = p.HiddenKey()
end

local function build(content)
    local page
    page = Kit.Page("dots", content, layout)
    page.items = {}
    page.ui = { paths = {} }
    page.sections = {}
    page.headers = Kit.Pool(function()
        return Kit.Header(page.scroll.child)
    end)
    page.ui.headers = page.headers
    page.stage = Stage.New(page.scroll.child)
    page.ui.stage = page.stage

    local function section(title)
        local s = { title = title, items = {} }
        page.sections[#page.sections + 1] = s
        return s
    end
    local function toggle(s, key, label, desc, hidden)
        return control(page, s, "toggle", { path = P .. key, label = label, desc = desc, hidden = hidden })
    end

    local shown = section(L("Anzeige auf", "Shown on"))
    toggle(shown, "target", L("Ziel", "Target"))
    toggle(shown, "focus", L("Fokus", "Focus"))
    toggle(shown, "plates", L("Gegnerische Namensplaketten", "Enemy nameplates"))

    local display = section(L("Darstellung", "Display"))
    control(page, display, "select", { path = P .. "mode", label = L("Schadensbereich", "Damage area"), values = modes })
    control(page, display, "color", { path = P .. "color", alpha = true, label = L("Farbe und Deckkraft", "Colour and opacity"),
        hidden = function()
            return Dots.Mode() == "kill"
        end })
    toggle(display, "number", L("Verbleibender Schaden als Zahl", "Remaining damage as a number"))
    control(page, display, "select", { path = P .. "plateNumber", label = L("Zahl an Namensplaketten", "Number on nameplates"),
        values = numberPlaces, hidden = function()
            return DB.Get(P .. "number") ~= true or DB.Get(P .. "plates") ~= true
        end })

    local kill = section(L("Todesprognose", "Kill forecast"))
    toggle(kill, "skull", L("Totenkopf", "Skull"),
        L("Erscheint, wenn deine DoTs für den Tod des Gegners reichen.", "Appears when your DoTs are enough to kill the enemy."))
    control(page, kill, "slider", { path = P .. "killSize", min = 10, max = 32, step = 1, unit = "px",
        label = L("Größe des Totenkopfs", "Skull size"), hidden = skullOff })
    toggle(kill, "highlight", L("Schein hinter dem Totenkopf", "Glow behind the skull"), nil, skullOff)
    control(page, kill, "select", { path = P .. "caution", label = L("Prognose", "Forecast"), values = cautions,
        desc = L("Vorsichtig zeigt den Totenkopf erst, wenn die Prognose das Leben um ein Zehntel übertrifft.",
            "Careful shows the skull only once the forecast exceeds the health by a tenth."), hidden = skullOff })

    local renew = section(L("Erneuern", "Renewing"))
    toggle(renew, "refresh", L("Erneuern anzeigen", "Show when to renew"),
        L("Markiert den Zauber auf deiner Aktionsleiste, sobald ein neuer Wurf keine Restzeit mehr verschenkt.",
            "Marks the spell on your action bar once a new cast no longer wastes remaining time."))

    -- which controls are hidden right now; a change lays the page out again
    function page.HiddenKey()
        local key = {}
        for i = 1, #page.items do
            key[i] = isHidden(page.items[i].def) and "1" or "0"
        end
        return table.concat(key)
    end

    page.onShow = function(p)
        p:Listen({ "ZUI_SETTING_CHANGED" }, function(path)
            if path ~= nil and string.sub(path, 1, #P) ~= P then
                return
            end
            -- an enabled module restyles its displays itself; without it the stage needs the same push
            if not Dots.Active() then
                W.Restyle()
            end
            if p.HiddenKey() ~= p.hiddenKey then
                p:Refresh()
                return
            end
            for i = 1, #p.items do
                local c = p.items[i].c
                if c.def and c.frame:IsShown() then
                    c:Refresh()
                end
            end
        end)
        p:Listen({ "PLAYER_REGEN_DISABLED" }, function()
            p.stage:Stop()
        end)
    end
    page.onHide = function(p)
        p.stage:Stop()
    end
    return page
end

Config.RegisterCustomPage("dots", build)
