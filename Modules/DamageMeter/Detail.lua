local ADDON, ns = ...

local L, D, C, DB = ns.L, ns.D, ns.C, ns.DB
local DM = ns.DM
local Data = DM.Data

-- The detail window of the damage meter: one player, all skills with amount, per second and share, overkill and avoidable
-- markers, and (damage done) the top targets. It reads data only out of combat; on combat start it keeps its content and stops
-- reading, after combat it reads once more. Window pattern of Modules/LootRoll/History.lua.
local Detail = {}
DM.Detail = Detail

local WIDTH, HEIGHT, PAD = 420, 460, 10
local ROW_H, MAX_SPELLS, MAX_TARGETS = 18, 20, 8
local NAME = "ZenialUIDMDetail"

local state -- { view, typeKey, name, class, spec, src }
local frozen = false
local dirty = false

local function fmt(n)
    return AbbreviateNumbers(n)
end

local function pct(part, whole)
    if type(part) == "number" and type(whole) == "number" and whole > 0 then
        return math.floor(part / whole * 100 + 0.5)
    end
    return nil
end

-- A secret spell id (in combat) gives a secret name and icon: only type() looks at them, never a truth test.
local function spellName(id)
    local api = _G.C_Spell
    if not (api and api.GetSpellName) then return "" end
    local ok, name = pcall(api.GetSpellName, id)
    if ok and type(name) ~= "nil" then return name end
    return ""
end

local function spellTexture(id)
    local api = _G.C_Spell
    if not (api and api.GetSpellTexture) then return nil end
    local ok, tex = pcall(api.GetSpellTexture, id)
    if ok and type(tex) ~= "nil" then return tex end
    return nil
end

local function savePosition(x, y)
    DB.Set("modules.damagemeter.detailX", x)
    DB.Set("modules.damagemeter.detailY", y)
end

local function makeRow(f)
    local content = f.scroll.child
    local row = { frame = CreateFrame("Frame", nil, content) }
    local r = row.frame
    r:SetHeight(ROW_H)
    row.bar = D.bar(r, {})
    row.bar:SetPoint("TOPLEFT", r, "TOPLEFT", ROW_H + 2, 0)
    row.bar:SetPoint("BOTTOMRIGHT", r, "BOTTOMRIGHT", 0, 0)
    row.icon = r:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(ROW_H, ROW_H)
    row.icon:SetPoint("LEFT", r, "LEFT", 0, 0)
    row.over = CreateFrame("Frame", nil, r)
    row.over:SetAllPoints(r)
    row.over:SetFrameLevel(row.bar:GetFrameLevel() + 2)
    row.text = D.text(row.over, "body", 11, "theme")
    row.text:SetPoint("LEFT", r, "LEFT", ROW_H + 6, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    row.value = D.text(row.over, "number", 11, "theme")
    row.value:SetPoint("RIGHT", r, "RIGHT", -4, 0)
    row.value:SetJustifyH("RIGHT")
    row.value:SetWordWrap(false)
    row.text:SetPoint("RIGHT", row.value, "LEFT", -4, 0)
    r:Hide()
    return row
end

local function rowAt(f, index)
    local row = f.rows[index]
    if not row then
        row = makeRow(f)
        f.rows[index] = row
    end
    return row
end

local function build()
    if Detail.frame then return Detail.frame end
    local Kit = ns.Config.Kit
    local f = CreateFrame("Frame", NAME, ns.Root)
    f:SetSize(WIDTH, HEIGHT)
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        if type(self.GetCenter) == "function" and ns.Root and type(ns.Root.GetCenter) == "function" then
            local x, y = self:GetCenter()
            local rx, ry = ns.Root:GetCenter()
            if x and rx then savePosition(x - rx, y - ry) end
        end
    end)
    f:SetPoint("CENTER", ns.Root, "CENTER", tonumber(DB.Get("modules.damagemeter.detailX")) or 0,
        tonumber(DB.Get("modules.damagemeter.detailY")) or 0)
    f:Hide()
    D.panel(f)
    ns.Kit.FamilyTrack(f, {})
    f.rows = {}
    local head = CreateFrame("Frame", nil, f)
    head:EnableMouse(false)
    head:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -4)
    head:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -4)
    head:SetHeight(32)
    f.specIcon = head:CreateTexture(nil, "ARTWORK")
    f.specIcon:SetSize(20, 20)
    f.specIcon:SetPoint("LEFT", head, "LEFT", PAD - 4, 0)
    f.name = D.text(head, "strong", "label")
    f.name:SetPoint("LEFT", f.specIcon, "RIGHT", 6, 0)
    f.name:SetJustifyH("LEFT")
    head.Text = f.name
    ns.Kit.FamilyHeadTrack(head, { text = f.name, lift = 0, clearRight = 28,
        reset = function() if f.nameColor then f.name:SetTextColor(f.nameColor[1], f.nameColor[2], f.nameColor[3]) end end,
        after = function(_, ink)
            f.headInk = ink
            if f.closeButton then
                f.closeButton.ink = ink
                f.closeButton.paint(false)
            end
        end })
    local close = ns.Config.IconButton(f, "close", 22)
    f.closeButton, close.ink = close, f.headInk
    close.paint(false)
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -6)
    close:SetScript("OnClick", function() Detail.Close() end)
    if type(_G.UISpecialFrames) == "table" then _G.UISpecialFrames[#_G.UISpecialFrames + 1] = NAME end

    -- only the window's own hide (close, ESC) drops the state; a hidden parent (Alt-Z) keeps it
    f:SetScript("OnHide", function(self)
        if not self:IsShown() then state, frozen, dirty = nil, false, false end
    end)
    f.typeButton = Kit.Button(f)
    f.typeButton.frame:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -(PAD + 28))
    f.summary = D.text(f, "body", "small")
    f.summary:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -(PAD + 58))
    f.summary:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, -(PAD + 58))
    f.summary:SetJustifyH("LEFT")
    f.summary:SetWordWrap(false)
    f.summary:SetTextColor(D.color("muted"))
    f.scroll = ns.Config.NewScroll(f)
    f.scroll.frame:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -(PAD + 78))
    f.scroll.frame:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -PAD, PAD)
    f.targetsTitle = D.text(f.scroll.child, "strong", "small")
    f.targetsTitle:SetJustifyH("LEFT")
    f.targetsTitle:SetText(L("Ziele", "Targets"))
    f.targetsTitle:Hide()
    f.empty = D.text(f.scroll.child, "body", "small")
    f.empty:SetPoint("TOPLEFT", f.scroll.child, "TOPLEFT", 4, -4)
    f.empty:SetTextColor(D.color("muted"))
    f.empty:SetText(L("Keine Daten", "No data"))
    f.empty:Hide()
    f.typeText = function() return f.typeLabel or "" end
    Detail.frame = f
    return f
end

local function findByName(list, name)
    for i = 1, #list do
        if C.plain(list[i].name) == name then return list[i] end
    end
    return nil
end

local function sortedSpells(list)
    local out = {}
    for i, spell in ipairs(list) do
        local amount = C.plain(spell.totalAmount)
        if type(amount) == "number" then out[#out + 1] = { spell = spell, index = i, amount = amount } end
    end
    table.sort(out, function(a, b)
        if a.amount ~= b.amount then return a.amount > b.amount end
        return a.index < b.index
    end)
    return out
end

local function targetRows(view, name)
    local out = {}
    local enemies = Data.Sources(view, "EnemyDamageTaken")
    for _, enemy in ipairs(enemies) do
        local spells = Data.Spells(view, "EnemyDamageTaken", enemy)
        if spells then
            local sum = 0
            for _, spell in ipairs(spells) do
                local details = spell.combatSpellDetails
                local unit = type(details) == "table" and C.plain(details.unitName) or nil
                local amount = C.plain(spell.totalAmount)
                if unit == name and type(amount) == "number" then
                    sum = sum + amount
                end
            end
            if sum > 0 then out[#out + 1] = { name = C.plain(enemy.name), class = enemy.classFilename, amount = sum, index = #out } end
        end
    end
    table.sort(out, function(a, b)
        if a.amount ~= b.amount then return a.amount > b.amount end
        return a.index < b.index
    end)
    while #out > MAX_TARGETS do out[#out] = nil end
    return out
end

local function paintColors(f)
    f.summary:SetTextColor(D.color("muted"))
    f.empty:SetTextColor(D.color("muted"))
    f.targetsTitle:SetTextColor(D.color("text"))
    for _, row in ipairs(f.rows) do
        row.text:SetTextColor(D.color("text"))
        row.value:SetTextColor(D.color("text"))
    end
end

local function paint(f, src, list, groupTotal)
    local view, typeKey = state.view, state.typeKey
    f.typeLabel = Data.Label(typeKey)
    f.typeButton:Configure({ label = f.typeLabel, width = 190, run = function() Detail.PickType() end })
    local class = src.classFilename or state.class
    local r, g, b = D.classColor(class)
    f.nameColor = { r, g, b }
    f.name:SetText(state.name)
    f.name:SetTextColor(r, g, b)
    local spec = C.plain(src.specIconID)
    if spec then
        f.specIcon:SetTexture(spec)
        f.specIcon:Show()
    else
        f.specIcon:Hide()
    end
    local total = C.plain(src.totalAmount)
    local per = C.plain(src.amountPerSecond)
    local parts = {}
    if type(total) == "number" then parts[#parts + 1] = L("Summe", "Total") .. " " .. fmt(total) end
    if type(per) == "number" then parts[#parts + 1] = fmt(per) .. "/s" end
    local share = pct(total, groupTotal)
    if share then parts[#parts + 1] = L("Anteil", "Share") .. " " .. share .. "%" end
    f.summary:SetText(table.concat(parts, "   "))

    for _, row in ipairs(f.rows) do row.frame:Hide() end
    f.targetsTitle:Hide()
    paintColors(f)
    local sorted = sortedSpells(list or {})
    local n = math.min(#sorted, MAX_SPELLS)
    local y = 0
    local top = sorted[1] and sorted[1].amount or 0
    local base = type(total) == "number" and total > 0 and total or top
    for i = 1, n do
        local spell, amount = sorted[i].spell, sorted[i].amount
        local over, rate = C.plain(spell.overkillAmount), C.plain(spell.amountPerSecond)
        local row = rowAt(f, i)
        row.kind = "spell"
        row.frame:ClearAllPoints()
        row.frame:SetPoint("TOPLEFT", f.scroll.child, "TOPLEFT", 0, -y)
        row.frame:SetPoint("TOPRIGHT", f.scroll.child, "TOPRIGHT", -8, -y)
        row.icon:SetTexture(spellTexture(spell.spellID))
        row.icon:Show()
        local text = spellName(spell.spellID)
        if type(over) == "number" and over > 0 then
            text = text .. "  " .. L("Overkill", "Overkill") .. " " .. fmt(over)
        end
        if C.plain(spell.isDeadly) == true then text = text .. "  " .. L("tödlich", "deadly") end
        if C.plain(spell.isAvoidable) == true then text = text .. "  " .. L("vermeidbar", "avoidable") end
        row.text:SetText(text)
        D.setBar(row.bar, amount, top > 0 and top or 1)
        D.barColor(row.bar, D.classColor(class))
        local value = fmt(amount)
        if type(rate) == "number" then value = value .. "  " .. fmt(rate) .. "/s" end
        local p = pct(amount, base)
        if p then value = value .. "  " .. p .. "%" end
        row.value:SetText(value)
        row.frame:Show()
        y = y + ROW_H + 2
    end
    local used = n
    if typeKey == "DamageDone" then
        local targets = targetRows(view, state.name)
        if #targets > 0 then
            y = y + 6
            f.targetsTitle:ClearAllPoints()
            f.targetsTitle:SetPoint("TOPLEFT", f.scroll.child, "TOPLEFT", 4, -y)
            f.targetsTitle:Show()
            y = y + ROW_H
            local tTop = targets[1].amount
            for i, target in ipairs(targets) do
                used = used + 1
                local row = rowAt(f, used)
                row.kind = "target"
                row.frame:ClearAllPoints()
                row.frame:SetPoint("TOPLEFT", f.scroll.child, "TOPLEFT", 0, -y)
                row.frame:SetPoint("TOPRIGHT", f.scroll.child, "TOPRIGHT", -8, -y)
                row.icon:Hide()
                row.text:SetText(target.name or "")
                D.setBar(row.bar, target.amount, tTop)
                D.barColor(row.bar, D.classColor(target.class))
                local value = fmt(target.amount)
                local p = pct(target.amount, type(total) == "number" and total or nil)
                if p then value = value .. "  " .. p .. "%" end
                row.value:SetText(value)
                row.frame:Show()
                y = y + ROW_H + 2
            end
        end
    end
    f.empty:SetShown(used == 0)
    f.scroll:SetContentHeight(math.max(1, y))
end

-- Reads the data and paints. keepOld: the player is not in the fresh list - keep what is shown.
local function refresh(keepOld)
    local f = Detail.frame
    if not (f and state) or C.inCombat() then return end
    local list = Data.Sources(state.view, state.typeKey)
    local src = findByName(list, state.name)
    if not src then
        if keepOld then return end
        for _, row in ipairs(f.rows) do row.frame:Hide() end
        f.targetsTitle:Hide()
        f.typeLabel = Data.Label(state.typeKey)
        f.typeButton:Configure({ label = f.typeLabel, width = 190, run = function() Detail.PickType() end })
        f.summary:SetText("")
        f.empty:Show()
        return
    end
    local groupTotal = 0
    for _, entry in ipairs(list) do
        local amount = C.plain(entry.totalAmount)
        if type(amount) == "number" then groupTotal = groupTotal + amount end
    end
    local spells = Data.Spells(state.view, state.typeKey, src)
    paint(f, src, spells or {}, groupTotal)
    dirty = false
end

function Detail.Open(view, typeKey, src)
    if C.inCombat() or type(src) ~= "table" then return end
    if typeKey == "Deaths" then
        local id = C.plain(src.deathRecapID)
        if id and type(_G.OpenDeathRecapUI) == "function" then
            _G.OpenDeathRecapUI(id)
        end
        return
    end
    local name = C.plain(src.name)
    if type(name) ~= "string" then return end
    local f = build()
    state = { view = view, typeKey = typeKey, name = name, class = src.classFilename }
    frozen, dirty = false, false
    f:Show()
    refresh(false)
end

function Detail.Close()
    if Detail.frame then Detail.frame:Hide() end
    state, frozen, dirty = nil, false, false
end

function Detail.IsOpen()
    return Detail.frame ~= nil and Detail.frame:IsShown() == true
end

function Detail.SetType(key)
    if not state then return end
    state.typeKey = key
    if frozen or C.inCombat() then
        dirty = true
        return
    end
    refresh(false)
end

function Detail.PickType()
    if not state or C.inCombat() then return end
    local items = {}
    for _, entry in ipairs(Data.Types()) do
        if entry.key ~= "Deaths" then items[#items + 1] = { value = entry.key, label = entry.label, active = entry.key == state.typeKey } end
    end
    DM.Popups.Pick(Detail.frame.typeButton.frame, items, function(key) Detail.SetType(key) end)
end

function Detail.OnCombatStart()
    if Detail.IsOpen() then frozen = true end
end

function Detail.OnCombatEnd()
    if not frozen then return end
    frozen = false
    if Detail.IsOpen() then refresh(not dirty) end
end
