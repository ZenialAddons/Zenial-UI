local ADDON, ns = ...

-- Notifications: the settings pages (N-04). A root page with the switch, the intensity cards and the preview stage, and
-- one child page per area (cooldowns and resets, procs, buffs and debuffs). Each area shows the kind of
-- notification, a test button and, where there is one, the list of detected abilities; everything else is behind the
-- collapsed section "Advanced". Every setting has exactly one control. The pages are built on their first display, listen
-- only while they are visible and stop the preview when they are left.
local D, DB, L, Config, Schema, Controls, Notify = ns.D, ns.DB, ns.L, ns.Config, ns.Schema, ns.Controls, ns.Notify
local Kit = Config.Kit
local Stage = Notify.Stage

local ROW_H = 40
local CARD_H = 64

Schema.Page({ id = "notify", order = 180, group = "combat", icon = "cooldowns",
    title = L("Benachrichtigungen", "Notifications"),
    tabs = { { "_root", L("Allgemein", "General") }, { "notify.cooldowns", L("Abklingzeiten & Resets", "Cooldowns & resets") },
        { "notify.procs", L("Procs", "Procs") }, { "notify.auras", L("Stärkungen & Schwächungen", "Buffs & debuffs") } },
    desc = L("Hinweise bei zurückgesetzten Abklingzeiten und ablaufenden Stärkungen.",
        "Alerts for reset cooldowns and expiring buffs.") })
Schema.Page({ id = "notify.cooldowns", parent = "notify", order = 10, icon = "cooldowns",
    title = L("Abklingzeiten & Resets", "Cooldowns & resets"),
    desc = L("Ein Reset erscheint als Symbol in der Hinweisreihe.", "A reset shows as an icon in the alert row.") })
Schema.Page({ id = "notify.procs", parent = "notify", order = 20, icon = "cooldowns",
    title = L("Procs", "Procs"),
    desc = L("Ton und Effekt, wenn das Spiel einen Proc meldet.", "Sound and effect when the game reports a proc.") })
Schema.Page({ id = "notify.auras", parent = "notify", order = 30, icon = "auras",
    title = L("Stärkungen & Schwächungen", "Buffs & debuffs"),
    desc = L("Bald ablaufende Auren färben ihre Zeit, fehlende Dauer-Stärkungen stehen in der Hinweisreihe.",
        "Auras about to expire colour their time, missing long-term buffs show in the alert row.") })

-- Pieces ------------------------------------------------------------------------------------------------------------------------

local function off()
    return DB.Get("notify.enabled") ~= true
end

local function modeValues()
    return {
        { "both", L("Visuell und Ton", "Visual and sound") },
        { "visual", L("Nur visuell", "Visual only") },
        { "off", L("Aus", "Off") },
    }
end

local function soundValues()
    local list = ns.Sound and ns.Sound.LIST or {}
    local out = {}
    for i = 1, #list do
        out[i] = { list[i].key, list[i].label }
    end
    return out
end

-- A page depends on a module: while it is switched off (registered, not active) its controls are greyed out and a line at
-- the top says so.
local function moduleOff(id)
    local m = ns.Modules and ns.Modules.Get(id)
    return m ~= nil and m.active ~= true
end

local function newBanner(parent)
    local b = {}
    local f = CreateFrame("Frame", nil, parent)
    b.frame = f
    b.button = Kit.Button(f)
    b.button.frame:SetPoint("RIGHT", f, "RIGHT", 0, 0)
    b.button:Configure({ label = L("Zum Modul", "Go to the module"), run = function()
        -- the switch stands in the header of the module's page
        local page = b.id and Kit.ModulePage(b.id)
        if page then
            Config.Select(page)
        end
    end })
    b.text = Kit.Text(f, "body", "small", "muted")
    b.text:SetPoint("LEFT", f, "LEFT", 0, 0)
    b.text:SetPoint("RIGHT", b.button.frame, "LEFT", -10, 0)
    b.text:SetWordWrap(false)
    function b:Set(id)
        self.id = id
        local m = ns.Modules and ns.Modules.Get(id)
        self.text:SetText(string.format(L("Das Modul „%s“ ist ausgeschaltet.", "The module \"%s\" is switched off."),
            m and m.title or id))
    end
    return b
end

-- Creates the settings row of a path once (a pooled control of the schema pages) and remembers it on the page. The row
-- is greyed out while notifications are off, except the switch that turns them on again.
local function control(page, kind, def)
    def.disabled = def.path ~= "notify.enabled" and function()
        return off() or page.blocked == true
    end or nil
    local c = Controls.Acquire(kind, page.scroll.child)
    c.frame:Hide()
    local item = { c = c, def = def }
    page.items[#page.items + 1] = item
    page.ui.paths[def.path] = c
    return item
end

local function place(page, item)
    local c = item.c
    c:Bind(item.def)
    c.frame:Show()
    c.frame.zuiFlat = c.height
    page.flow:Row(c.frame, c.height)
end

local function header(page, text)
    local h = page.headers:Next()
    h:Set(text)
    page.flow:Row(h.frame, 38)
end

local function selectItem(page, path, label, values, set)
    return control(page, "select", { path = path, label = label, values = values, set = set })
end

local function soundItem(page, path, label)
    return selectItem(page, path, label, soundValues, function(value)
        DB.Set(path, value)
        if ns.Sound and ns.Sound.Test then
            ns.Sound.Test(value)
        end
    end)
end

local function toggleItem(page, path, label, desc)
    return control(page, "toggle", { path = path, label = label, desc = desc })
end

-- The select of the kind of notification with the test button and a small icon the test plays on, left of the box.
local function modeItem(page, path, kind, slot)
    local item = selectItem(page, path, L("Benachrichtigung", "Notification"), modeValues)
    local c = item.c
    local icon = Stage.Icon(c.frame, 28)
    local button = Kit.Button(c.frame)
    button.frame:SetPoint("RIGHT", c.input, "LEFT", -34, 0)
    icon.frame:SetPoint("RIGHT", button.frame, "LEFT", -10, 0)
    page.test = { icon = icon, button = button, kind = kind, slot = slot }
    page.ui.test = page.test
    return item
end

local function paintTest(page)
    local t = page.test
    if not t then
        return
    end
    t.icon.tex:SetTexture((Stage.Sample(t.slot)))
    t.button:Configure({ label = L("Testen", "Test"), enabled = not off() and not page.blocked, run = function()
        Stage.Play(t.kind, t.icon)
    end })
end

-- The ability row ---------------------------------------------------------------------------------------------------------------

local Row = {}
Row.__index = Row

-- Switch state from the stored deviation of the spell; `enabled` false greys the row. Rows with a status line name a
-- switched-off spell "Ignored".
function Row:Paint(enabled)
    local entry = self.entry
    if not entry then
        return
    end
    -- an entry with several ranks (entry.ids) is ignored while every rank is switched off; the switch sets them all
    local ids = entry.ids or { entry.spellID }
    local ignored = true
    for i = 1, #ids do
        if not Notify.SpellOff(ids[i], self.category) then
            ignored = false
        end
    end
    self.switch:Configure({ on = not ignored, enabled = enabled, onChange = function(value)
        for i = 1, #ids do
            Notify.SetSpellOff(ids[i], self.category, not value)
        end
        self:Paint(enabled)
    end })
    if self.status then
        self.status:SetText(ignored and L("Ignoriert", "Ignored") or "")
    end
    self.icon:SetAlpha(enabled and 1 or 0.5)
    self.name:SetAlpha(enabled and 1 or 0.5)
end

function Row:Set(entry, enabled)
    self.entry = entry
    self.icon:SetTexture(entry.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
    self.name:SetText(entry.name or (L("Zauber", "Spell") .. " " .. tostring(entry.spellID)))
    self:Paint(enabled)
end

local function newRow(parent, category, status)
    local r = setmetatable({ category = category }, Row)
    local f = CreateFrame("Frame", nil, parent)
    D.panel(f, { surface = "panel", shadow = false })
    r.frame = f
    r.icon = f:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(26, 26)
    r.icon:SetPoint("LEFT", f, "LEFT", 8, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.switch = Kit.Switch(f)
    r.switch.frame:SetPoint("RIGHT", f, "RIGHT", -10, 0)
    r.name = Kit.Text(f, "strong", "label", "text")
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
    if status then
        r.status = Kit.Text(f, "body", "small", "muted", "RIGHT")
        r.status:SetPoint("RIGHT", r.switch.frame, "LEFT", -8, 0)
        r.name:SetPoint("RIGHT", r.status, "LEFT", -6, 0)
    else
        r.name:SetPoint("RIGHT", r.switch.frame, "LEFT", -8, 0)
    end
    r.name:SetWordWrap(false)
    return r
end

-- The list of detected abilities: one row per ability in as many columns as fit, or one sentence while there is none.
-- def.desc (optional) stands above the rows, def.status gives each row a status line.
local function newList(page, def)
    local source, emptyText = def.source, def.empty
    local list = { rows = Kit.Pool(function()
        return newRow(page.scroll.child, def.category, def.status)
    end), note = Kit.Note(page.scroll.child), banner = newBanner(page.scroll.child), needs = def.needs }
    list.note.frame:Hide()
    list.banner.frame:Hide()
    if def.desc then
        list.desc = Kit.Note(page.scroll.child)
        list.desc.frame:Hide()
    end
    function list:Clear()
        self.rows:Reset()
        self.note.frame:Hide()
        self.banner.frame:Hide()
        if self.desc then
            self.desc.frame:Hide()
        end
    end
    function list:Layout()
        local flow = page.flow
        self:Clear()
        if self.needs and moduleOff(self.needs) then
            self.banner:Set(self.needs)
            self.banner.frame:Show()
            flow:Row(self.banner.frame, 34)
            return
        end
        local entries = source()
        if #entries == 0 then
            self.note.frame:Show()
            flow:Row(self.note.frame, self.note:Set(emptyText, "muted", flow.inner) + 4)
            return
        end
        if self.desc then
            self.desc.frame:Show()
            flow:Row(self.desc.frame, self.desc:Set(def.desc, "muted", flow.inner) + 4)
        end
        local enabled = not off()
        local frames = {}
        for i = 1, #entries do
            local row = self.rows:Next()
            row:Set(entries[i], enabled)
            frames[i] = row.frame
        end
        flow:Cols(frames, ROW_H, 300, 10)
    end
    function list:Paint()
        local enabled = not off()
        for i = 1, self.rows.used do
            self.rows.items[i]:Paint(enabled)
        end
    end
    return list
end

local function detected(method, owner)
    return function()
        local watch
        if owner == "Auras" then
            watch = ns.Auras and ns.Auras.Warn
        else
            watch = ns.CD and ns.CD.Watch
        end
        local fn = type(watch) == "table" and watch[method]
        if type(fn) ~= "function" then
            return {}
        end
        local ok, list = pcall(fn)
        return ok and type(list) == "table" and list or {}
    end
end

-- Page frame -----------------------------------------------------------------------------------------------------------------------

-- Light update while the page is shown: the state of the controls, the cards and the rows follows a changed setting
-- without laying the page out again.
local function update(page, path)
    page.blocked = page.needs ~= nil and moduleOff(page.needs)
    for i = 1, #page.items do
        local c = page.items[i].c
        if c.def and c.frame:IsShown() then
            c:Refresh()
        end
    end
    paintTest(page)
    if page.list then
        page.list:Paint()
    end
    if page.paintCards then
        page.paintCards()
    end
    -- a new threshold replays the expiry preview
    if path == "notify.expireAt" and page.test and page.test.kind == "expire" then
        Stage.Play("expire", page.test.icon)
    end
end

local function newPage(id, content, layout)
    local page
    page = Kit.Page(id, content, function(p)
        for i = 1, #p.items do
            p.items[i].c.frame:Hide()
        end
        p.headers:Reset()
        p.blocked = p.needs ~= nil and moduleOff(p.needs)
        layout(p)
    end)
    page.items = {}
    page.ui = { paths = {} }
    page.headers = Kit.Pool(function()
        return Kit.Header(page.scroll.child)
    end)
    page.ui.headers = page.headers
    page.onShow = function(p)
        p:Listen({ "ZUI_SETTING_CHANGED" }, function(path)
            if path ~= nil and string.sub(path, 1, 8) == "modules." then
                p:Refresh()
            elseif path == nil or string.sub(path, 1, 6) == "notify" then
                update(p, path)
            end
        end)
        p:Listen({ "ZUI_WATCH_CHANGED", "ZUI_WARN_BUFFS_CHANGED", "ZUI_PROC_EVENTS" }, function()
            p:Refresh()
        end)
    end
    page.onHide = function()
        Stage.StopAll()
    end
    return page
end

-- Root page ----------------------------------------------------------------------------------------------------------------------

local LEVELS = { { 1, L("Dezent", "Subtle") }, { 2, L("Standard", "Standard") }, { 3, L("Intensiv", "Intense") } }

local function newCard(parent, level, title, onPick)
    local card = { level = level, enabled = true, selected = false }
    local f = CreateFrame("Button", nil, parent)
    D.panel(f, { surface = "raised", shadow = false })
    card.frame = f
    card.title = Kit.Text(f, "strong", "label", "text", "CENTER")
    card.title:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -14)
    card.title:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -14)
    card.title:SetWordWrap(false)
    card.title:SetText(title)
    card.pips = {}
    for i = 1, 3 do
        local pip = f:CreateTexture(nil, "OVERLAY")
        pip:SetSize(14, 6)
        pip:SetPoint("BOTTOM", f, "BOTTOM", (i - 2) * 20, 14)
        card.pips[i] = pip
    end
    function card:Paint()
        local panel = f.zuiPanel
        if self.selected then
            panel:SetBorderColor(D.color("accent"))
        elseif self.hot and self.enabled then
            panel:SetBorderColor(D.color("lineStrong"))
        else
            panel:SetBorderColor(nil)
        end
        for i = 1, 3 do
            self.pips[i]:SetColorTexture(D.color(i <= level and (self.selected and "accent" or "text") or "lineStrong"))
        end
        f:SetAlpha(self.enabled and 1 or 0.5)
    end
    f:SetScript("OnEnter", function()
        card.hot = true
        card:Paint()
    end)
    f:SetScript("OnLeave", function()
        card.hot = false
        card:Paint()
    end)
    f:SetScript("OnClick", function()
        if card.enabled then
            onPick(level)
        end
    end)
    D.register(card, function()
        card:Paint()
    end)
    return card
end

local function buildRoot(content)
    local page
    local function layout(p)
        place(p, p.switch)
        header(p, L("Stärke", "Intensity"))
        local frames = {}
        for i = 1, #p.cards do
            frames[i] = p.cards[i].frame
        end
        p.flow:Cols(frames, CARD_H, 140, 12)
        p.paintCards()
        p.flow:Gap(6)
        header(p, L("Vorschau", "Preview"))
        p.stage:Refresh()
        p.flow:Row(p.stage.frame, Stage.HEIGHT)
        p.flow:Gap(8)
        p.flow:Row(p.note.frame, p.note:Set(L("Hinweise erscheinen in der Hinweisreihe nahe der Spielfigur, die du im Layout-Editor verschieben kannst.",
            "Alerts appear in the alert row near your character, which you can move in the layout editor."), "muted", p.flow.inner) + 4)
    end
    page = newPage("notify", content, layout)
    local child = page.scroll.child
    page.switch = toggleItem(page, "notify.enabled", L("Benachrichtigungen", "Notifications"))
    page.stage = Stage.New(child)
    page.note = Kit.Note(child)
    page.cards = {}
    for i = 1, #LEVELS do
        page.cards[i] = newCard(child, LEVELS[i][1], LEVELS[i][2], function(level)
            DB.Set("notify.intensity", level)
            page.stage:PlayReset()
        end)
    end
    page.paintCards = function()
        local on = not off()
        local current = DB.Get("notify.intensity")
        for i = 1, #page.cards do
            local card = page.cards[i]
            card.enabled = on
            card.selected = card.level == current
            card.frame:SetEnabled(on)
            card:Paint()
        end
    end
    page.ui.paths["notify.intensity"] = page.cards
    page.ui.cards, page.ui.stage = page.cards, page.stage
    local hide = page.onHide
    page.onHide = function(p)
        page.stage:Stop()
        hide(p)
    end
    return page
end

-- Child pages ------------------------------------------------------------------------------------------------------------------

-- Whether the game has reported a proc in this session. The client of this game does not send the proc events (probe
-- P-27): a sound or effect for procs is possible only after one came, so the settings stay hidden until then.
local function procEvents()
    local CD = ns.CD
    return type(CD) == "table" and type(CD.ProcEventsSeen) == "function" and CD.ProcEventsSeen() == true
end

-- def: id, mode (path), kind (the preview), slot (stand-in icon), list (source and empty sentence), advanced(page) -> items,
-- gate (optional): returns false while the page has nothing that works; the page then shows def.gateText only.
local function buildChild(def, content)
    local page
    local function layout(p)
        p.banner.frame:SetShown(p.blocked)
        if p.blocked then
            p.banner:Set(p.needs)
            p.flow:Row(p.banner.frame, 34)
        end
        local gated = def.gate ~= nil and not def.gate()
        p.gateNote.frame:SetShown(gated)
        p.section.frame:SetShown(not gated)
        if gated then
            if p.list then
                p.list:Clear()
            end
            p.flow:Row(p.gateNote.frame, p.gateNote:Set(def.gateText, "muted", p.flow.inner) + 4)
            return
        end
        place(p, p.mode)
        paintTest(p)
        if p.list then
            if p.blocked then
                p.list:Clear()
            else
                header(p, def.list.title)
                p.list:Layout()
                p.flow:Gap(8)
            end
        end
        p.flow:Row(p.section.frame, 36)
        if p.section.open then
            for i = 1, #p.advanced do
                place(p, p.advanced[i])
            end
        end
    end
    page = newPage(def.id, content, layout)
    page.needs = def.needs
    page.banner = newBanner(page.scroll.child)
    page.banner.frame:Hide()
    page.ui.banner = page.banner
    page.gateNote = Kit.Note(page.scroll.child)
    page.gateNote.frame:Hide()
    page.ui.gateNote = page.gateNote
    page.mode = modeItem(page, def.mode, def.kind, def.slot)
    if def.list then
        page.list = newList(page, def.list)
        page.ui.list = page.list
    end
    page.advanced = def.advanced(page)
    page.section = Kit.Section(page.scroll.child, L("Erweitert", "Advanced"), function()
        page:Refresh()
    end)
    page.ui.section, page.ui.advanced = page.section, page.advanced
    return page
end

local CHILDREN = {
    { id = "notify.cooldowns", mode = "notify.cooldowns.mode", kind = "reset", slot = 1, needs = "cooldowns",
        list = { category = "cooldowns", title = L("Erkannte Fähigkeiten", "Detected abilities"), source = detected("List"),
            empty = L("Hier erscheinen Fähigkeiten, sobald sie erkannt wurden.",
                "Abilities appear here once they have been detected.") },
        advanced = function(page)
            return {
                soundItem(page, "notify.kinds.reset.sound", L("Ton bei Reset", "Reset sound")),
                toggleItem(page, "notify.kinds.reset.text", L("Name anzeigen", "Show name"),
                    L("Der Name steht unter dem Symbol in der Hinweisreihe.", "The name shows under the icon in the alert row.")),
                toggleItem(page, "notify.iconStates",
                    L("Reichweite und Ressource auf Abklingzeit-Symbolen", "Range and resource on cooldown icons"),
                    L("Rot außerhalb der Reichweite, blau ohne Ressource.", "Red out of range, blue without resource.")),
            }
        end },
    { id = "notify.procs", mode = "notify.procs.mode", kind = "proc", slot = 2, needs = "cooldowns", gate = procEvents,
        gateText = L("Das Spiel meldet Procs nicht an Addons. Ton und Effekt sind deshalb nicht möglich. Die Procs in der Hinweisreihe zeigt das Spiel selbst.",
            "The game does not report procs to addons, so a sound or effect is not possible. The game itself shows the procs in the alert row."),
        list = { category = "procs", title = L("Erkannte Procs", "Detected procs"), source = detected("Procs"),
            empty = L("Hier erscheinen Procs, nachdem sie einmal ausgelöst haben.",
                "Procs appear here after they have triggered once.") },
        advanced = function(page)
            return { soundItem(page, "notify.kinds.proc.sound", L("Ton bei Proc", "Proc sound")) }
        end },
    { id = "notify.auras", mode = "notify.auras.mode", kind = "expire", slot = 3, needs = "auras",
        list = { category = "auras", needs = "cooldowns", title = L("Dauer-Stärkungen", "Long-term buffs"), source = detected("Buffs", "Auras"),
            status = true,
            desc = L("Ausgeschaltete Stärkungen melden weder Fehlen noch Ablauf. Fehlende Stärkungen erscheinen nur außerhalb des Kampfes.",
                "Switched-off buffs report neither missing nor expiring. Missing buffs only show outside combat."),
            empty = L("Eine Dauer-Stärkung erscheint hier, sobald du sie einmal außerhalb des Kampfes gewirkt hast.",
                "A long-term buff appears here once you have cast it outside combat.") },
        advanced = function(page)
            return {
                control(page, "slider", { path = "notify.expireAt", min = 2, max = 15, step = 1, unit = "s",
                    label = L("Warnen ab", "Warn at"),
                    desc = L("Restzeit, ab der die Zeit einer Stärkung oder Schwächung die Farbe wechselt.",
                        "Remaining time at which the time of a buff or debuff changes colour.") }),
                soundItem(page, "notify.kinds.missing.sound", L("Ton bei fehlender Stärkung", "Missing buff sound")),
                toggleItem(page, "notify.fixClick", L("Erinnerungen per Klick beheben", "Fix reminders by click"),
                    L("Linksklick auf die Erinnerung wirkt den Zauber, Rechtsklick ignoriert ihn.",
                        "Left click on a reminder casts the spell, right click ignores it.")),
            }
        end },
}

Config.RegisterCustomPage("notify", buildRoot)
for i = 1, #CHILDREN do
    local def = CHILDREN[i]
    Config.RegisterCustomPage(def.id, function(content)
        return buildChild(def, content)
    end)
end
