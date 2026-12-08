local ADDON, ns = ...

local L, D, C = ns.L, ns.D, ns.C
local DM = ns.DM
local Data = DM.Data

-- The skill tooltip of the damage meter: an own frame in the design (not GameTooltip), so the secret amounts of the own row can
-- be shown in combat. Up to 8 skill lines with icon, name, bar and amount. Out of combat the lines are sorted and carry the
-- share in percent; in combat (secret amounts) they stay in the API order and only go to SetValue and SetText. No OnUpdate.
local Tip = {}
DM.Tip = Tip

local MAX_LINES = 8
local WIDTH, LINE_H, HEAD_H, PAD, GAP = 240, 16, 30, 6, 2

local function build()
    if Tip.frame then return Tip.frame end
    local f = CreateFrame("Frame", "ZenialUIDMTip", _G.UIParent)
    f:SetFrameStrata("TOOLTIP")
    f:EnableMouse(false)
    f:SetWidth(WIDTH)
    f:Hide()
    D.panel(f, { surface = "raised" })
    ns.Kit.FamilyTrack(f, { compact = true })
    f.name = D.text(f, "strong", 11)
    f.name:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -PAD)
    f.name:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, -PAD)
    f.name:SetJustifyH("LEFT")
    f.name:SetWordWrap(false)
    f.kind = D.text(f, "body", 10)
    f.kind:SetPoint("TOPLEFT", f.name, "BOTTOMLEFT", 0, -1)
    f.kind:SetJustifyH("LEFT")
    f.kind:SetTextColor(D.color("muted"))
    f.lines = {}
    for i = 1, MAX_LINES do
        local line = CreateFrame("Frame", nil, f)
        line:SetHeight(LINE_H)
        line:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -(HEAD_H + PAD + (i - 1) * (LINE_H + GAP)))
        line:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, -(HEAD_H + PAD + (i - 1) * (LINE_H + GAP)))
        line.bar = D.bar(line, {})
        line.bar:SetPoint("TOPLEFT", line, "TOPLEFT", LINE_H + 2, 0)
        line.bar:SetPoint("BOTTOMRIGHT", line, "BOTTOMRIGHT", 0, 0)
        line.icon = line:CreateTexture(nil, "ARTWORK")
        line.icon:SetSize(LINE_H, LINE_H)
        line.icon:SetPoint("LEFT", line, "LEFT", 0, 0)
        line.over = CreateFrame("Frame", nil, line)
        line.over:SetAllPoints(line)
        line.over:SetFrameLevel(line.bar:GetFrameLevel() + 2)
        line.text = D.text(line.over, "body", 10, "theme")
        line.text:SetPoint("LEFT", line, "LEFT", LINE_H + 6, 0)
        line.text:SetJustifyH("LEFT")
        line.text:SetWordWrap(false)
        line.value = D.text(line.over, "number", 10, "theme")
        line.value:SetPoint("RIGHT", line, "RIGHT", -4, 0)
        line.value:SetJustifyH("RIGHT")
        line.value:SetWordWrap(false)
        line.text:SetPoint("RIGHT", line.value, "LEFT", -4, 0)
        line:Hide()
        f.lines[i] = line
    end
    f.note = D.text(f, "body", 10)
    f.note:SetJustifyH("LEFT")
    f.note:SetWordWrap(false)
    f.note:SetTextColor(D.color("muted"))
    f.hint = D.text(f, "body", 10)
    f.hint:SetJustifyH("LEFT")
    f.hint:SetWordWrap(false)
    f.hint:SetTextColor(D.color("muted"))
    Tip.frame = f
    return f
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

-- Plain geometry: the row's screen centre against the screen centre; the tip goes to the side with more room.
local function placeAt(f, row)
    local anchor = row.frame or row
    f:ClearAllPoints()
    local x
    if anchor.GetCenter and anchor.GetEffectiveScale then
        local cx = anchor:GetCenter()
        local scale = anchor:GetEffectiveScale()
        if type(cx) == "number" and type(scale) == "number" then
            x = cx * scale
        end
    end
    local root = _G.UIParent
    local mid
    if root.GetCenter and root.GetEffectiveScale then
        local cx = root:GetCenter()
        local scale = root:GetEffectiveScale()
        if type(cx) == "number" and type(scale) == "number" then
            mid = cx * scale
        end
    end
    if x and mid and x > mid then
        f:SetPoint("TOPRIGHT", anchor, "TOPLEFT", -4, 0)
    else
        f:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 4, 0)
    end
end

local function allPlain(list)
    for _, spell in ipairs(list) do
        if C.secret(spell.totalAmount) or type(spell.totalAmount) ~= "number" then
            return false
        end
    end
    return true
end

local function paintHead(f, view, typeKey, src)
    f.name:SetText(src.name)
    f.name:SetTextColor(D.classColor(src.classFilename))
    f.kind:SetText(Data.Label(typeKey))
end

local function layout(f, used, hint)
    local y = HEAD_H + PAD + used * (LINE_H + GAP)
    f.hint:ClearAllPoints()
    if hint then
        f.hint:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -y)
        f.hint:SetText(hint)
        f.hint:Show()
        y = y + LINE_H
    else
        f.hint:Hide()
    end
    f:SetHeight(y + PAD)
end

function Tip.Show(row, view, typeKey, src)
    if not row or type(src) ~= "table" then
        Tip.Hide()
        return
    end
    local f = build()
    f.kind:SetTextColor(D.color("muted"))
    f.note:SetTextColor(D.color("muted"))
    f.hint:SetTextColor(D.color("muted"))
    local list, reason = Data.Spells(view, typeKey, src)
    if list and #list == 0 then
        list, reason = nil, "none"
    end
    if not list then
        if reason ~= "combat" then
            Tip.Hide()
            return
        end
        paintHead(f, view, typeKey, src)
        for i = 1, MAX_LINES do f.lines[i]:Hide() end
        f.note:ClearAllPoints()
        f.note:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -(HEAD_H + PAD))
        f.note:SetText(L("Details nach dem Kampf", "Details after combat"))
        f.note:Show()
        layout(f, 0, nil)
        f:SetHeight(HEAD_H + PAD + LINE_H + PAD)
        placeAt(f, row)
        f:Show()
        return
    end
    f.note:Hide()
    local plain = allPlain(list)
    local shown = {}
    for i, spell in ipairs(list) do shown[i] = spell end
    if plain then
        table.sort(shown, function(a, b) return a.totalAmount > b.totalAmount end)
    end
    local total = 0
    if plain then
        for _, spell in ipairs(shown) do total = total + spell.totalAmount end
    end
    paintHead(f, view, typeKey, src)
    local used = math.min(#shown, MAX_LINES)
    local top = shown[1]
    for i = 1, MAX_LINES do
        local line = f.lines[i]
        local spell = i <= used and shown[i] or nil
        if spell then
            line.icon:SetTexture(spellTexture(spell.spellID))
            line.text:SetText(spellName(spell.spellID))
            D.setBar(line.bar, spell.totalAmount, top.totalAmount)
            D.barColor(line.bar, D.classColor(src.classFilename))
            if plain and total > 0 then
                line.value:SetFormattedText("%s  %d%%", AbbreviateNumbers(spell.totalAmount),
                    math.floor(spell.totalAmount / total * 100 + 0.5))
            else
                line.value:SetText(AbbreviateNumbers(spell.totalAmount))
            end
            line:Show()
        else
            line:Hide()
        end
    end
    local hint = (not C.inCombat()) and L("Klicken für Details", "Click for details") or nil
    layout(f, used, hint)
    placeAt(f, row)
    f:Show()
end

function Tip.Hide()
    if Tip.frame then Tip.frame:Hide() end
end

function Tip.IsShown()
    return Tip.frame ~= nil and Tip.frame:IsShown() == true
end
