local ADDON, ns = ...

-- Measuring aid for the amounts of the proc cards. Reported on 2026-12-03: with a raid marker on the target the figures of
-- a card stand about eight units too far right (the last figure is cut off and covers the "+"). Since then every line gets
-- one marker in front and the lead takes its shift off (LineAmount.lua). Measured on 2026-12-05: a line with a marker of
-- its own then stands another eight units too far right, but the source marker of the made lines (the diamond) added
-- nothing, in front of the first measurement's lines and behind the marker in front alike. Whether that hangs on the
-- symbol, on the place or on the number of markers is what this asks.
-- /zui procfx amounts shows sixteen cards for 30 seconds, made of public lines in the client's own combat log format, in
-- three columns: as the cards show a line (A none, B target skull, C source diamond and target skull, D target diamond,
-- E source diamond, F source and target skull), the other six symbols on the target (G to L), and four without the marker
-- in front and with the lead of a line without one (M to P, one amount each). A thin line marks where each amount is
-- meant to begin; the chat gets the width of each text and the place of its first figure as the client reports them.
-- Nothing is saved. Temporary: it goes again once the cause is fixed.
local PF = ns.ProcFx or {}
ns.ProcFx = PF
PF.commands = PF.commands or {}

local L = ns.L

local SHOWN, SIZE, STEP, COLUMN, ROWS = 30, 13, 46, 200, 6
local FIRST, SECOND = "412", "389"
local COLOR = { 1, .87, .6, 1 }
-- src / dest: the raid target symbol (1 to 8) in front of the unit; raw: without the marker in front
local VARIANTS = {
    { key = "A", de = "A  Ohne", en = "A  None" },
    { key = "B", de = "B  Ziel 8", en = "B  Target 8", dest = 8 },
    { key = "C", de = "C  Quelle 3, Ziel 8", en = "C  Source 3, target 8", src = 3, dest = 8 },
    { key = "D", de = "D  Ziel 3", en = "D  Target 3", dest = 3 },
    { key = "E", de = "E  Quelle 3", en = "E  Source 3", src = 3 },
    { key = "F", de = "F  Quelle 8, Ziel 8", en = "F  Source 8, target 8", src = 8, dest = 8 },
    { key = "G", de = "G  Ziel 1", en = "G  Target 1", dest = 1 },
    { key = "H", de = "H  Ziel 2", en = "H  Target 2", dest = 2 },
    { key = "I", de = "I  Ziel 4", en = "I  Target 4", dest = 4 },
    { key = "J", de = "J  Ziel 5", en = "J  Target 5", dest = 5 },
    { key = "K", de = "K  Ziel 6", en = "K  Target 6", dest = 6 },
    { key = "L", de = "L  Ziel 7", en = "L  Target 7", dest = 7 },
    { key = "M", de = "M  Roh: ohne", en = "M  Raw: none", raw = true },
    { key = "N", de = "N  Roh: Ziel 8", en = "N  Raw: target 8", dest = 8, raw = true },
    { key = "O", de = "O  Roh: Quelle 3, Ziel 8", en = "O  Raw: source 3, target 8", src = 3, dest = 8, raw = true },
    { key = "P", de = "P  Roh: Quelle 3", en = "P  Raw: source 3", src = 3, raw = true },
}

local cards, generation = {}, 0

local function icon(index, kind)
    return ("|Hicon:%d:%s|h|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_%d.blp:0|t|h"):format(2 ^ (index - 1), kind, index)
end

-- A made line with the variant's symbols in front of its units (the first unit is the source, the second the target).
local function made(LA, words, amount, variant)
    local line = LA.MadeLine(words, words.first .. " " .. words.last, amount, nil, true)
    local seen = 0
    return (line:gsub("|Hunit:", function(unit)
        seen = seen + 1
        local index
        if seen == 1 then index = variant.src elseif seen == 2 then index = variant.dest end
        if index then return icon(index, seen == 1 and "source" or "dest") .. unit end
    end))
end

local function number(fn, ...)
    local ok, value = pcall(fn, ...)
    if ok and type(value) == "number" then return value end
end

-- Left edge and width of the character at index, as the client reports them; nil where it does not tell.
local function area(text, index)
    if type(text.CalculateScreenAreaFromCharacterSpan) ~= "function" then return nil end
    local ok, areas = pcall(text.CalculateScreenAreaFromCharacterSpan, text, index, index)
    local first = ok and type(areas) == "table" and areas[1] or nil
    if type(first) == "table" and type(first.left) == "number" then return first.left, first.width end
end

local function fmt(value)
    return type(value) == "number" and ("%.1f"):format(value) or "?"
end

-- Width of a slot's text and the left edge of its first figure in it, as the client reports them.
local function report(key, slot, amount)
    local text = slot.text
    local okT, shown = pcall(text.GetText, text)
    local at = okT and type(shown) == "string" and shown:find("|cffffffff" .. amount .. "|r", 1, true) or nil
    local figure = at and area(text, at + 10) or nil
    return ("%s %s/%s"):format(key, fmt(number(text.GetStringWidth, text)), fmt(figure))
end

-- Without the marker in front and with the lead of a line that holds no texture: as the cards set a line before 2026-12-03.
local function raw(LA, slot, line, px)
    pcall(slot.blank.SetText, slot.blank, line)
    pcall(slot.text.SetText, slot.text, line .. string.rep(" ", LA.Pad(px, false)))
    slot.lead = LA.INK_LEAD * px
    slot:Layout()
end

local function guide(card, index, slot)
    card.guides = card.guides or {}
    local line = card.guides[index]
    if not line then
        line = card.frame:CreateTexture(nil, "OVERLAY")
        line:SetColorTexture(1, 0, 1, 1)
        card.guides[index] = line
    end
    local a = slot.anchor
    line:ClearAllPoints()
    if not (a and slot:Active()) then
        line:Hide()
        return
    end
    line:SetSize(ns.Pixel and ns.Pixel.px(1) or 1, 30)
    line:SetPoint("BOTTOMLEFT", a[1], a[2], a[3], a[4] - 4)
    line:Show()
end

local function hide()
    for _, card in pairs(cards) do
        pcall(card.frame.Hide, card.frame)
    end
end

local function show()
    local Cards, Card, LA = PF.Cards and PF.Cards.Manager, PF.Cards and PF.Cards.Card, PF.LineAmount
    local root = ns.Root
    if not (Cards and Card and LA and root) then
        ns.Print(L("Die Proc-Karten sind nicht geladen.", "The proc cards are not loaded."))
        return
    end
    local renderer = LA.Shared()
    local px = Card.AmountPx(SIZE)
    if not renderer:SelfTest(px) then
        ns.Print(L("Die Zahlenschrift steht noch nicht (", "The amount font is not ready (") .. tostring(renderer:Status())
            .. L("). Bitte gleich noch einmal.", "). Please try again in a moment."))
        return
    end
    local words = renderer:Words() or LA.ENGLISH
    local env = Cards.PreviewEnv()
    env.renderer = renderer
    local cfg = { size = SIZE, layout = "row", color = COLOR }
    generation = generation + 1
    local mine = generation
    for index, variant in ipairs(VARIANTS) do
        local card = cards[variant.key]
        if not card then
            card = Card.Create(env, root)
            cards[variant.key] = card
        end
        local items = { { line = made(LA, words, FIRST, variant) } }
        if not variant.raw then items[2] = { line = made(LA, words, SECOND, variant) } end
        Card.Fill(card, { main = L(variant.de, variant.en), sub = "", texture = Card.NEUTRAL_ICON, items = items }, cfg)
        if variant.raw and card.slots[1]:Active() then raw(LA, card.slots[1], items[1].line, px) end
        local column, row = math.floor((index - 1) / ROWS), (index - 1) % ROWS
        card.frame:ClearAllPoints()
        card.frame:SetPoint("TOPLEFT", root, "CENTER", -300 + column * COLUMN, 140 - row * STEP)
        card.frame:SetScale(1)
        card.frame:SetAlpha(1)
        card.frame:Show()
        for slotIndex = 1, 2 do
            guide(card, slotIndex, card.slots[slotIndex])
        end
    end
    -- the places are asked for one frame later, once the client has laid the texts out
    local function measure()
        if mine ~= generation then return end
        local fit = cards.A.slots[1].fit
        ns.Print(("Zahlenprobe px=%d, Skalierung %s / %s, %s/%s/%s/%s (Breite/Ziffer)"):format(px,
            fmt(number(root.GetEffectiveScale, root)), fmt(number(_G.UIParent.GetEffectiveScale, _G.UIParent)),
            fmt(fit and fit.shift), fmt(fit and fit.start), fmt(fit and fit.tail), fmt(cards.A.slots[1].lead)))
        local parts = {}
        for index, variant in ipairs(VARIANTS) do
            local slot = cards[variant.key].slots[1]
            parts[#parts + 1] = slot:Active() and report(variant.key, slot, FIRST) or variant.key .. " -"
            if #parts == 4 or index == #VARIANTS then
                ns.Print(table.concat(parts, "   "))
                parts = {}
            end
        end
    end
    local timer = _G.C_Timer
    if type(timer) == "table" and type(timer.After) == "function" then
        timer.After(.1, measure)
        timer.After(SHOWN, function()
            if mine == generation then hide() end
        end)
    else
        measure()
    end
end

PF.commands.amounts = function(arg)
    if arg == "off" then
        generation = generation + 1
        hide()
    else
        show()
    end
end
