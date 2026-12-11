local ADDON, ns = ...

-- The look and layout of one proc card: a flat box (raised surface, hairline in the card colour) with the icon flush in its left
-- end, the amounts beside it and the caption free above it (inside the box on a card without amounts). Ported from the layout
-- of ZENIAL Crit (NameplateCombat.lua), including the lifted "Miss": a miss label stands at the middle of the figures like the
-- "+", the trail carries that lift to the next element and the box bottom subtracts it.
--
-- Everything the card needs from the game comes in through env, so the layout runs without the client:
--   env.CreateFrame(kind, name, parent)   frame factory
--   env.font() -> file                    the font of caption, "+" and "Miss"
--   env.color(key) -> r, g, b, a          ZENIAL UI colour token (raised, text, muted)
--   env.edge() -> number                  one physical pixel in card units
--   env.tr(de, en) -> text
--   env.renderer                          line amount renderer (NewSlot), nil without
-- A protected amount stays an opaque line and only reaches a renderer slot; no protected text is measured.
local PF = ns.ProcFx or {}
ns.ProcFx = PF
PF.Cards = PF.Cards or {}
local Card = {}
PF.Cards.Card = Card

local MAX_HITS = 3
local AMOUNT_SCALE = 1.8   -- amounts are this much larger than the size setting
local CAPTION_SCALE = .85  -- the caption is this much smaller
local AMOUNT_BUDGET = 3.2  -- em reserved per protected amount where its end is not known
local PLUS_SCALE = .62
local PLUS_GAP = 3         -- between the ink of an amount and the "+"
-- Behind a protected amount the "+" stands this much further right: seen in the game on 2026-12-03, it stood about two
-- screen pixels nearer to the amount before it than to the one behind it. What follows the "+" keeps its place.
local PLUS_AFTER_LINE = 1.5
-- Where the figures' ink stands in an amount's text box, of the amount size: its foot this far above the box's bottom, and
-- this high (measured in the game at size 23).
local FIGURE_FOOT, FIGURE_HEIGHT = .22, .72
local BOX_PAD, PAD_LEFT, PAD_RIGHT, ROW_GAP, CAPTION_GAP = 5, 6, 7, 3, 2
local NEUTRAL_ICON = 134400 -- the preview and probe cards only, never a real proc card
-- An extra attack whose spell is not known (the combat-text path gives no ID) shows this icon (Ability_DualWield).
local EXTRA_ICON = 132147
local FACE_ALPHA = .94

Card.MAX_HITS = MAX_HITS
Card.AMOUNT_SCALE = AMOUNT_SCALE
Card.NEUTRAL_ICON = NEUTRAL_ICON
Card.EXTRA_ICON = EXTRA_ICON

function Card.AmountPx(size)
    return math.floor(size * AMOUNT_SCALE + .5)
end

-- The lift of "+" and "Miss" over the foot line of the figures at an amount size.
function Card.Lift(px)
    local plusPx = math.max(8, math.floor(px * PLUS_SCALE + .5))
    return math.floor((FIGURE_FOOT + FIGURE_HEIGHT / 2) * px - .45 * plusPx + .5), plusPx
end

-- Content ----------------------------------------------------------------------------------------------------------------

-- The content of a card for a proc: caption, hit count, icon and the amount items. amountsOn: the amounts may be shown (the
-- switch is on and the log colours are active); a line stays opaque, a miss has no figure.
-- Returns nil when there is nothing to show. env.spellName(id) / env.spellIcon(id) are optional.
function Card.Content(env, proc, cfg, amountsOn)
    local lines = type(proc.lines) == "table" and proc.lines or {}
    local main, sub = "", ""
    if cfg.name then
        local name = proc.name
        if type(name) ~= "string" or name == "" then
            local id = proc.spellID
            if env.spellName and type(id) == "number" and proc.source ~= "spell" then name = env.spellName(id) end
        end
        if type(name) ~= "string" or name == "" then
            name = proc.source == "extra" and env.tr("Extra-Angriff", "Extra attack") or env.tr("Proc", "Proc")
        end
        main = name
    end
    local count = #lines
    if cfg.group and proc.complete == true and count > 1 then
        sub = "\195\151" .. count
    end
    -- Windfury Weapon and Totem on the same swing: one card for both (their lines cannot be told apart)
    if type(proc.alsoSpellID) == "number" and cfg.name then
        sub = env.tr("+ Totem", "+ Totem")
    end
    local items = {}
    if amountsOn and proc.note ~= "many" then
        for _, entry in ipairs(lines) do
            if #items >= MAX_HITS then break end
            if entry.miss then
                items[#items + 1] = { miss = true }
            elseif entry.line ~= nil then
                items[#items + 1] = { line = entry.line }
            elseif type(entry.text) == "string" then
                items[#items + 1] = { text = entry.text } -- the preview only: plain figures
            end
        end
    end
    local texture
    if cfg.icon then
        texture = proc.icon
        if texture == nil and env.spellIcon and type(proc.spellID) == "number" and proc.source ~= "spell" then
            texture = env.spellIcon(proc.spellID)
        end
        if texture == nil and proc.source == "extra" then texture = EXTRA_ICON end
        -- never a card with the question-mark icon: without a texture there is no card
        if texture == nil then return nil end
    end
    if not texture and main == "" and sub == "" and #items == 0 then return nil end
    return { main = main, sub = sub, items = items, texture = texture }
end

-- The card object --------------------------------------------------------------------------------------------------------

function Card.Create(env, parent)
    local frame = env.CreateFrame("Frame", nil, parent)
    frame:EnableMouse(false)
    frame:Hide()
    local box = { fill = frame:CreateTexture(nil, "BACKGROUND"), edges = {} }
    -- the client refuses any text (even "") on a FontString without a font: every field gets one at once
    local function newText()
        local field = frame:CreateFontString(nil, "OVERLAY")
        field:SetFont(env.font(), 12, "OUTLINE")
        return field
    end
    for _, name in ipairs({ "top", "bottom", "left", "right" }) do
        box.edges[name] = frame:CreateTexture(nil, "BORDER")
    end
    local card = {
        env = env, frame = frame, box = box,
        divider = frame:CreateTexture(nil, "BORDER"),
        spell = frame:CreateTexture(nil, "ARTWORK"),
        main = newText(),
        sub = newText(),
        texts = {}, slots = {}, pluses = {},
    }
    card.spell:SetTexCoord(.08, .92, .08, .92)
    card.spell:Hide()
    for index = 1, MAX_HITS do
        card.texts[index] = newText()
        if env.renderer then card.slots[index] = env.renderer:NewSlot(frame) end
        if index < MAX_HITS then
            card.pluses[index] = newText()
        end
    end
    return card
end

local function setFont(card, field, size)
    field:SetFont(card.env.font(), size, "OUTLINE")
end

local function putText(card, field, value, size, x, y)
    field:SetText(value)
    field:SetShown(value ~= "")
    if value == "" then return 0 end
    setFont(card, field, size)
    field:ClearAllPoints()
    field:SetPoint("TOPLEFT", card.frame, "TOPLEFT", x, -y)
    return math.ceil(field:GetStringWidth())
end

function Card.Clear(card)
    for index = 1, MAX_HITS do
        card.texts[index]:SetText("")
        card.texts[index]:Hide()
        if card.slots[index] then card.slots[index]:Clear() end
        if card.pluses[index] then card.pluses[index]:Hide() end
    end
end

local function tint(field, env, key)
    local r, g, b, a = env.color(key)
    field:SetTextColor(r, g, b, a or 1)
end

-- Amounts side by side ("291 + 317") or stacked. Each element is anchored to the end of the one before it, so no protected
-- text is measured. bottom: the first row's text foot under the card's top; pitch: from one row to the next. Returns the
-- reserved width, the amounts shown and, for a row, where its last amount ends ({region, point, x, lift}), if that is known.
local function layoutItems(card, items, x, bottom, pitch, px, layout)
    Card.Clear(card)
    local env = card.env
    local column = layout == "column"
    local lift, plusPx = Card.Lift(px)
    local trail, width, shown = nil, 0, 0
    for _, item in ipairs(items) do
        local region, point, dx, dy
        local plus = not column and trail and card.pluses[shown] or nil
        if plus then
            plus:SetText("+")
            setFont(card, plus, plusPx)
            tint(plus, env, "muted")
            plus:ClearAllPoints()
            -- the "+" stands at the middle of the figures; what follows a lifted miss starts from its trail
            local nudge = trail[5] or 0
            plus:SetPoint("BOTTOMLEFT", trail[1], trail[2], trail[3] + PLUS_GAP + nudge, lift - (trail[4] or 0))
            plus:Show()
            region, point, dx, dy = plus, "BOTTOMRIGHT", PLUS_GAP - nudge, -lift
        else
            region, point, dx, dy = card.frame, "TOPLEFT", x, -(bottom + (column and shown * pitch or 0))
        end
        local index = shown + 1
        local placed, itemWidth, itemTrail = false, 0, nil
        if item.line ~= nil and card.slots[index] then
            local slot = card.slots[index]
            slot:Place(region, point, dx, dy)
            if slot:SetLine(item.line, px, #items == 1) then
                local tailRegion, tailPoint, tailX = slot:Trail()
                if tailRegion then itemTrail = { tailRegion, tailPoint, tailX, nil, PLUS_AFTER_LINE } end
                -- also in push mode: its field is nine figures wide, the box only as wide as an amount
                itemWidth = math.ceil(AMOUNT_BUDGET * px)
                placed = true
            end
        elseif item.text or item.miss then
            local label = card.texts[index]
            label:SetText(item.text or env.tr("Verfehlt", "Miss"))
            setFont(card, label, item.miss and plusPx or px)
            tint(label, env, item.miss and "muted" or "text")
            label:ClearAllPoints()
            label:SetPoint("BOTTOMLEFT", region, point, dx, dy + (item.miss and lift or 0))
            label:Show()
            itemTrail = { label, "BOTTOMRIGHT", 0, item.miss and lift or 0 }
            itemWidth = math.ceil(label:GetStringWidth())
            placed = true
        end
        if placed then
            shown = shown + 1
            trail = itemTrail
            if column then
                width = math.max(width, itemWidth)
            else
                width = width + itemWidth + (plus and 2 * PLUS_GAP + math.ceil(plus:GetStringWidth()) or 0)
            end
            -- a protected amount in push mode has no known end: nothing more fits in its row
            if not column and not trail then break end
        elseif plus then
            -- a refused line leaves no gap: the next amount takes its place
            plus:Hide()
        end
    end
    return width, shown, not column and trail or nil
end

-- Lays the card out for a model (Card.Content). cfg: size, layout, color. Sets the size of the frame and card.height.
function Card.Fill(card, model, cfg)
    local env = card.env
    local edge = env.edge()
    local size, color = cfg.size, cfg.color
    local px = Card.AmountPx(size)
    local captionPx = math.max(9, math.floor(size * CAPTION_SCALE + .5))
    local column = cfg.layout == "column"
    local hasItems = #model.items > 0
    local hasCaption = model.main ~= "" or model.sub ~= ""
    -- without amounts the caption stands inside the box
    local inside = hasCaption and not hasItems
    local rows = hasItems and (column and math.min(#model.items, MAX_HITS) or 1) or 0
    local rowHeight = math.ceil(FIGURE_HEIGHT * px)
    local height = hasItems and 2 * BOX_PAD + rows * rowHeight + (rows - 1) * ROW_GAP or captionPx + 2 * BOX_PAD
    local top = hasCaption and not inside and captionPx + CAPTION_GAP or 0

    card.spell:Hide()
    card.divider:Hide()
    local x = edge
    if model.texture then
        local cell = height - 2 * edge
        card.spell:SetTexture(model.texture)
        card.spell:SetSize(cell, cell)
        card.spell:ClearAllPoints()
        card.spell:SetPoint("TOPLEFT", card.frame, "TOPLEFT", edge, -(top + edge))
        card.spell:Show()
        card.divider:ClearAllPoints()
        card.divider:SetPoint("TOPLEFT", card.frame, "TOPLEFT", edge + cell, -(top + edge))
        card.divider:SetSize(edge, cell)
        card.divider:SetColorTexture(color[1], color[2], color[3], .55)
        card.divider:Show()
        x = edge + cell + edge
    end
    local contentX = x + PAD_LEFT

    local captionX = inside and contentX or edge
    local captionY = inside and top + math.floor((height - captionPx) / 2) or 0
    local mainWidth = putText(card, card.main, model.main, captionPx, captionX, captionY)
    card.main:SetTextColor(color[1], color[2], color[3], 1)
    local subX = captionX + (mainWidth > 0 and mainWidth + 4 or 0)
    local subWidth = putText(card, card.sub, model.sub, captionPx, subX, captionY)
    tint(card.sub, env, "muted")
    local captionWidth = subX - captionX + subWidth

    local rowWidth, shown, trail = 0, 0, nil
    local bottom = top + BOX_PAD + rowHeight + FIGURE_FOOT * px
    if hasItems then
        rowWidth, shown, trail = layoutItems(card, model.items, contentX, bottom, rowHeight + ROW_GAP, px, cfg.layout)
        if shown == 0 then
            -- every line was refused: the card of a proc without amounts
            return Card.Fill(card, { main = model.main, sub = model.sub, items = {}, texture = model.texture }, cfg)
        end
    else
        Card.Clear(card)
    end

    local boxWidth
    if hasItems then boxWidth = contentX + rowWidth + PAD_RIGHT + edge
    elseif inside then boxWidth = contentX + captionWidth + PAD_RIGHT + edge
    else boxWidth = x end
    local box = card.box
    box.fill:ClearAllPoints()
    box.fill:SetPoint("TOPLEFT", card.frame, "TOPLEFT", 0, -top)
    if trail then
        -- the box ends behind the last figure; the width of a protected amount is never asked for
        box.fill:SetPoint("BOTTOMRIGHT", trail[1], trail[2], trail[3] + PAD_RIGHT + edge, bottom - top - height - (trail[4] or 0))
    else
        box.fill:SetSize(boxWidth, height)
    end
    local fr, fg, fb, fa = env.color("raised")
    box.fill:SetColorTexture(fr, fg, fb, (fa or 1) * FACE_ALPHA)
    local e = box.edges
    e.top:ClearAllPoints()
    e.top:SetPoint("TOPLEFT", box.fill, "TOPLEFT", 0, 0)
    e.top:SetPoint("TOPRIGHT", box.fill, "TOPRIGHT", 0, 0)
    e.top:SetHeight(edge)
    e.bottom:ClearAllPoints()
    e.bottom:SetPoint("BOTTOMLEFT", box.fill, "BOTTOMLEFT", 0, 0)
    e.bottom:SetPoint("BOTTOMRIGHT", box.fill, "BOTTOMRIGHT", 0, 0)
    e.bottom:SetHeight(edge)
    e.left:ClearAllPoints()
    e.left:SetPoint("TOPLEFT", box.fill, "TOPLEFT", 0, 0)
    e.left:SetPoint("BOTTOMLEFT", box.fill, "BOTTOMLEFT", 0, 0)
    e.left:SetWidth(edge)
    e.right:ClearAllPoints()
    e.right:SetPoint("TOPRIGHT", box.fill, "TOPRIGHT", 0, 0)
    e.right:SetPoint("BOTTOMRIGHT", box.fill, "BOTTOMRIGHT", 0, 0)
    e.right:SetWidth(edge)
    for _, texture in pairs(e) do
        texture:SetColorTexture(color[1], color[2], color[3], .85)
        texture:Show()
    end
    box.fill:Show()

    card.height = top + height
    card.frame:SetSize(math.max(inside and 0 or captionWidth + edge, boxWidth), card.height)
end
