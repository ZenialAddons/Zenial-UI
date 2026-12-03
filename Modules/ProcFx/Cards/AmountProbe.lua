local ADDON, ns = ...

-- Measuring aid for the amounts of the proc cards. Reported on 2026-12-03: with a raid marker on the target the figures of
-- a card stand about eight units too far right (the last figure is cut off and covers the "+"); the cause in the client is
-- not known. /zui procfx amounts shows five cards for 30 seconds, made of public lines in the client's own combat log
-- format: without a raid marker, with one on the target, with one on both units, and the first two again with left-aligned
-- texts. A thin line marks where each amount is meant to begin; the chat gets the places the client reports. Nothing is
-- saved. Temporary: it goes again once the cause is fixed.
local PF = ns.ProcFx or {}
ns.ProcFx = PF
PF.commands = PF.commands or {}

local L = ns.L

local SHOWN, SIZE, STEP = 30, 13, 46
local FIRST, SECOND = "412", "389"
local COLOR = { 1, .87, .6, 1 }
local VARIANTS = {
    { key = "A", de = "A  Ohne Markierung", en = "A  No marker", marks = "none" },
    { key = "B", de = "B  Ziel markiert", en = "B  Target marked", marks = "dest" },
    { key = "C", de = "C  Beide markiert", en = "C  Both marked", marks = "both" },
    { key = "D", de = "D  Ohne, linksbündig", en = "D  None, left-aligned", marks = "none", left = true },
    { key = "E", de = "E  Ziel markiert, linksbündig", en = "E  Target marked, left-aligned", marks = "dest", left = true },
}

local cards, generation = {}, 0

local function made(LA, words, amount, marks)
    local line = LA.MadeLine(words, words.first .. " " .. words.last, amount, nil, marks == "none")
    if marks == "dest" then
        line = (line:gsub("|Hicon:%d+:source|h.-|h", "", 1))
    end
    return line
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

-- Where the amount of a slot is meant to begin and where the client says it stands.
local function report(key, slot, amount)
    local text, blank, fit = slot.text, slot.blank, slot.fit
    local right = number(blank.GetRight, blank)
    local lead = slot.lead or 0
    local meant = right and fit and right - fit.start + fit.shift - lead or nil
    local okT, shown = pcall(text.GetText, text)
    local at = okT and type(shown) == "string" and shown:find("|cffffffff" .. amount .. "|r", 1, true) or nil
    local before, beforeW, figure, figureW
    if at then
        before, beforeW = area(text, at + 9)
        figure, figureW = area(text, at + 10)
    end
    ns.Print(("%s soll %s | ist %s (%s) / %s (%s) | Text %s bis %s, breit %s | leer bis %s | %s/%s/%s/%s"):format(
        key, fmt(meant), fmt(before), fmt(beforeW), fmt(figure), fmt(figureW),
        fmt(number(text.GetLeft, text)), fmt(number(text.GetRight, text)), fmt(number(text.GetStringWidth, text)),
        fmt(right), fmt(fit and fit.shift), fmt(fit and fit.start), fmt(fit and fit.tail), fmt(lead)))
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
    ns.Print(("Zahlenprobe px=%d, Skalierung %s / %s"):format(px, fmt(number(root.GetEffectiveScale, root)),
        fmt(number(_G.UIParent.GetEffectiveScale, _G.UIParent))))
    for index, variant in ipairs(VARIANTS) do
        local card = cards[variant.key]
        if not card then
            card = Card.Create(env, root)
            cards[variant.key] = card
        end
        local model = {
            main = L(variant.de, variant.en), sub = "", texture = Card.NEUTRAL_ICON,
            items = { { line = made(LA, words, FIRST, variant.marks) }, { line = made(LA, words, SECOND, variant.marks) } },
        }
        Card.Fill(card, model, cfg)
        if variant.left then
            for _, slot in ipairs(card.slots) do
                pcall(slot.text.SetJustifyH, slot.text, "LEFT")
                pcall(slot.blank.SetJustifyH, slot.blank, "LEFT")
            end
        end
        card.frame:ClearAllPoints()
        card.frame:SetPoint("TOPLEFT", root, "CENTER", -80, 140 - (index - 1) * STEP)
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
        for _, variant in ipairs(VARIANTS) do
            local card = cards[variant.key]
            if card.slots[1]:Active() then
                report(variant.key, card.slots[1], FIRST)
            else
                ns.Print(variant.key .. L(": keine Zahl gezeigt", ": no amount shown"))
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
