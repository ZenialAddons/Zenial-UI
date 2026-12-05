local ADDON, ns = ...

-- Measuring aid for the amounts of the proc cards. Measured with it on 2026-12-05: a raid marker in front of a line's target
-- moves the figures behind it eight units to the right, one in front of the source moves nothing and the symbol makes no
-- difference; the renderer asks the client since then whether a line holds one (LineAmount.lua, Renderer:Marked). The
-- client only tells that a line holds a marker, not where: a line's only marker is the target's unless the player
-- carries one, so each card says here whether its made line is one of a marked player.
-- /zui procfx amounts shows six cards for 30 seconds, made of public lines in the client's own combat log format: without a
-- marker, with one in front of the target, of the source and of both, and two with amounts of two, four and one figure.
-- A thin line marks where each amount is meant to begin. The made lines lack the lead of a combat log line
-- (LineAmount.lua, INK_LEAD), so the cards are laid out without it. The chat gets what the client told.
-- Nothing is saved. Temporary: it goes again once the amounts stand right in the game.
local PF = ns.ProcFx or {}
ns.ProcFx = PF
PF.commands = PF.commands or {}

local L = ns.L

local SHOWN, SIZE, STEP = 30, 13, 46
local COLOR = { 1, .87, .6, 1 }
-- marks: as LineAmount.MadeLine takes them (true = none); amounts: the figures of the card, "T" stands for the separator
local PAIR, MIXED = { "412", "389" }, { "80", "1T506", "7" }
local VARIANTS = {
    { key = "A", de = "A  Ohne Markierung", en = "A  No marker", marks = true, amounts = PAIR },
    { key = "B", de = "B  Ziel markiert", en = "B  Target marked", marks = "dest", amounts = PAIR },
    { key = "C", de = "C  Quelle markiert", en = "C  Source marked", marks = "source", source = true, amounts = PAIR },
    { key = "D", de = "D  Beide markiert", en = "D  Both marked", source = true, amounts = PAIR },
    { key = "E", de = "E  Ohne, 80 + 1506 + 7", en = "E  None, 80 + 1506 + 7", marks = true, amounts = MIXED },
    { key = "F", de = "F  Ziel, 80 + 1506 + 7", en = "F  Target, 80 + 1506 + 7", marks = "dest", amounts = MIXED },
}

local cards, generation = {}, 0

local function number(fn, ...)
    local ok, value = pcall(fn, ...)
    if ok and type(value) == "number" then return value end
end

local function fmt(value)
    return type(value) == "number" and ("%.1f"):format(value) or "?"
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
    local counted, counts = renderer:MarkTest()
    ns.Print(("Zahlenprobe px=%d, Skalierung %s / %s, Markierungen %s (%s)"):format(px, fmt(number(root.GetEffectiveScale, root)),
        fmt(number(_G.UIParent.GetEffectiveScale, _G.UIParent)), counted and "erkannt" or "nicht erkannt", tostring(counts)))
    local found = {}
    -- the made lines have no lead of their own, and whether the player is marked is each card's own
    local inkLead, sourceMarked = LA.INK_LEAD, rawget(renderer, "SourceMarked")
    LA.INK_LEAD = 0
    local done, problem = pcall(function()
        for index, variant in ipairs(VARIANTS) do
            local card = cards[variant.key]
            if not card then
                card = Card.Create(env, root)
                cards[variant.key] = card
            end
            local items = {}
            for at, amount in ipairs(variant.amounts) do
                amount = amount:gsub("T", words.separator)
                items[at] = { line = LA.MadeLine(words, words.first .. " " .. words.last, amount, nil, variant.marks) }
            end
            renderer.SourceMarked = function() return variant.source == true end
            Card.Fill(card, { main = L(variant.de, variant.en), sub = "", texture = Card.NEUTRAL_ICON, items = items }, cfg)
            card.frame:ClearAllPoints()
            card.frame:SetPoint("TOPLEFT", root, "CENTER", -80, 140 - (index - 1) * STEP)
            card.frame:SetScale(1)
            card.frame:SetAlpha(1)
            card.frame:Show()
            for slotIndex, slot in ipairs(card.slots) do
                guide(card, slotIndex, slot)
            end
            local slot = card.slots[1]
            found[#found + 1] = variant.key .. " " .. (not slot:Active() and "-" or slot.marked and "Ziel" or "ohne")
        end
    end)
    LA.INK_LEAD = inkLead
    renderer.SourceMarked = sourceMarked
    if not done then
        ns.Print("Zahlenprobe: " .. tostring(problem))
        return
    end
    ns.Print("Erkannt: " .. table.concat(found, "   "))
    local timer = _G.C_Timer
    if type(timer) == "table" and type(timer.After) == "function" then
        timer.After(SHOWN, function()
            if mine == generation then hide() end
        end)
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
